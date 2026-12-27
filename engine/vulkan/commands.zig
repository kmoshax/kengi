//! What the GPU is told to do, and in which order.
const vk = @import("vulkan.zig");
const allOf = @import("memory.zig").allOf;
const Image = vk.Image;
const c = vk.c;
const device = vk.device;

pub const CommandList = struct {
    pool: c.VkCommandPool = null,
    commands: c.VkCommandBuffer = null,

    pub fn init(gpu: *const vk.Gpu) !CommandList {
        var self: CommandList = .{};
        try vk.check(device.CreateCommandPool(gpu.device, &.{
            .sType = c.VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO,
            .queueFamilyIndex = gpu.family,
        }, null, &self.pool));
        try vk.check(device.AllocateCommandBuffers(gpu.device, &.{
            .sType = c.VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO,
            .commandPool = self.pool,
            .level = c.VK_COMMAND_BUFFER_LEVEL_PRIMARY,
            .commandBufferCount = 1,
        }, &self.commands));
        return self;
    }

    pub fn free(self: CommandList, gpu: *const vk.Gpu) void {
        device.DestroyCommandPool(gpu.device, self.pool, null);
    }

    /// Empties the list. The GPU must be done with it.
    pub fn begin(self: CommandList, gpu: *const vk.Gpu) !c.VkCommandBuffer {
        try vk.check(device.ResetCommandPool(gpu.device, self.pool, 0));
        try vk.check(device.BeginCommandBuffer(self.commands, &.{
            .sType = c.VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO,
            .flags = c.VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT,
        }));
        return self.commands;
    }

    pub fn end(self: CommandList) !void {
        try vk.check(device.EndCommandBuffer(self.commands));
    }
};

/// What is drawn next uses this.
pub fn use(commands: c.VkCommandBuffer, pipeline: c.VkPipeline) void {
    device.CmdBindPipeline(commands, c.VK_PIPELINE_BIND_POINT_GRAPHICS, pipeline);
}

/// Runs a compute shader in so many groups. What it writes can be used by whatever comes next.
pub fn compute(commands: c.VkCommandBuffer, pipeline: c.VkPipeline, wide: u32, high: u32) void {
    computeBeside(commands, pipeline, wide, high);
    finishWritingBuffers(commands);
}

/// The same, but it may run at the same time as whatever is computed next. `finishWritingBuffers` has to follow.
pub fn computeBeside(commands: c.VkCommandBuffer, pipeline: c.VkPipeline, wide: u32, high: u32) void {
    device.CmdBindPipeline(commands, c.VK_PIPELINE_BIND_POINT_COMPUTE, pipeline);
    device.CmdDispatch(commands, wide, high, 1);
}

/// The same with as many groups as another compute shader has written into the first three numbers of a buffer.
pub fn computeCounted(commands: c.VkCommandBuffer, pipeline: c.VkPipeline, counts: c.VkBuffer) void {
    device.CmdBindPipeline(commands, c.VK_PIPELINE_BIND_POINT_COMPUTE, pipeline);
    device.CmdDispatchIndirect(commands, counts, 0);
    finishWritingBuffers(commands);
}

/// Makes all of a buffer 0.
pub fn clear(commands: c.VkCommandBuffer, buffer: c.VkBuffer) void {
    device.CmdFillBuffer(commands, buffer, 0, c.VK_WHOLE_SIZE, 0);
    finishWritingBuffers(commands);
}

/// What was computed before can be used from now on.
pub fn finishWritingBuffers(commands: c.VkCommandBuffer) void {
    const written = c.VkMemoryBarrier2{
        .sType = c.VK_STRUCTURE_TYPE_MEMORY_BARRIER_2,
        .srcStageMask = c.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT,
        .srcAccessMask = c.VK_ACCESS_2_MEMORY_WRITE_BIT,
        .dstStageMask = c.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT,
        .dstAccessMask = c.VK_ACCESS_2_MEMORY_READ_BIT | c.VK_ACCESS_2_MEMORY_WRITE_BIT,
    };
    device.CmdPipelineBarrier2(commands, &.{
        .sType = c.VK_STRUCTURE_TYPE_DEPENDENCY_INFO,
        .memoryBarrierCount = 1,
        .pMemoryBarriers = &written,
    });
}

/// Fills an image from a buffer. Each region says where in it one level begins.
pub fn fill(commands: c.VkCommandBuffer, image: Image, from: c.VkBuffer, regions: []const c.VkBufferImageCopy2) void {
    discard(commands, image);
    device.CmdCopyBufferToImage2(commands, &.{
        .sType = c.VK_STRUCTURE_TYPE_COPY_BUFFER_TO_IMAGE_INFO_2,
        .srcBuffer = from,
        .dstImage = image.handle,
        .dstImageLayout = vk.general,
        .regionCount = @intCast(regions.len),
        .pRegions = regions.ptr,
    });
    finishWriting(commands, image);
}

/// Everything drawn into the image before is finished, and it can be read.
pub fn finishWriting(commands: c.VkCommandBuffer, image: Image) void {
    barrier(commands, image.handle, image.format, vk.general, vk.general);
}

/// The image is about to be drawn from scratch.
pub fn discard(commands: c.VkCommandBuffer, image: Image) void {
    barrier(commands, image.handle, image.format, c.VK_IMAGE_LAYOUT_UNDEFINED, vk.general);
}

/// Everything written before is finished and visible, and the image has the new layout. This waits for more than
/// strictly needed, which costs little with a handful of passes and rules out a whole class of mistakes.
pub fn barrier(commands: c.VkCommandBuffer, image: c.VkImage, format: c.VkFormat, from: c.VkImageLayout, to: c.VkImageLayout) void {
    const change = c.VkImageMemoryBarrier2{
        .sType = c.VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER_2,
        .srcStageMask = c.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT,
        .srcAccessMask = c.VK_ACCESS_2_MEMORY_WRITE_BIT,
        .dstStageMask = c.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT,
        .dstAccessMask = c.VK_ACCESS_2_MEMORY_READ_BIT | c.VK_ACCESS_2_MEMORY_WRITE_BIT,
        .oldLayout = from,
        .newLayout = to,
        .srcQueueFamilyIndex = c.VK_QUEUE_FAMILY_IGNORED,
        .dstQueueFamilyIndex = c.VK_QUEUE_FAMILY_IGNORED,
        .image = image,
        .subresourceRange = allOf(format),
    };
    device.CmdPipelineBarrier2(commands, &.{
        .sType = c.VK_STRUCTURE_TYPE_DEPENDENCY_INFO,
        .imageMemoryBarrierCount = 1,
        .pImageMemoryBarriers = &change,
    });
}
