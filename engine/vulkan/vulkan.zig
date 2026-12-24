//! A thin layer over Vulkan: finds the GPU, loads functions, and makes buffers, images and pipelines.
const std = @import("std");
const At = @import("shaders").At;
pub const c = @import("c");
pub const Window = @import("window.zig").Window;

/// Every image stays in this layout, which costs next to nothing on GPUs of today.
pub const general = c.VK_IMAGE_LAYOUT_GENERAL;

fn Fn(comptime name: []const u8) type {
    return @typeInfo(@field(c, "PFN_vk" ++ name)).optional.child;
}
const instance_names = .{
    "DestroyInstance",
    "EnumeratePhysicalDevices",
    "GetPhysicalDeviceProperties2",
    "GetPhysicalDeviceFeatures2",
    "GetPhysicalDeviceMemoryProperties",
    "GetPhysicalDeviceQueueFamilyProperties",
    "EnumerateDeviceExtensionProperties",
    "CreateDevice",
    "GetDeviceProcAddr",
    "DestroySurfaceKHR",
    "GetPhysicalDeviceSurfaceSupportKHR",
    "GetPhysicalDeviceSurfaceCapabilitiesKHR",
    "GetPhysicalDeviceSurfaceFormatsKHR",
    "GetPhysicalDeviceSurfacePresentModesKHR",
};
const device_names = .{
    "DestroyDevice",
    "GetDeviceQueue",
    "DeviceWaitIdle",
    "QueueSubmit2",
    "CreateCommandPool",
    "ResetCommandPool",
    "DestroyCommandPool",
    "AllocateCommandBuffers",
    "BeginCommandBuffer",
    "EndCommandBuffer",
    "CreateFence",
    "DestroyFence",
    "WaitForFences",
    "ResetFences",
    "CreateSemaphore",
    "DestroySemaphore",
    "CreateBuffer",
    "DestroyBuffer",
    "GetBufferMemoryRequirements",
    "BindBufferMemory",
    "GetBufferDeviceAddress",
    "CreateImage",
    "DestroyImage",
    "GetImageMemoryRequirements",
    "BindImageMemory",
    "CreateImageView",
    "DestroyImageView",
    "AllocateMemory",
    "FreeMemory",
    "MapMemory",
    "CreateSampler",
    "DestroySampler",
    "CreateDescriptorSetLayout",
    "DestroyDescriptorSetLayout",
    "CreateDescriptorPool",
    "DestroyDescriptorPool",
    "AllocateDescriptorSets",
    "UpdateDescriptorSets",
    "CreatePipelineLayout",
    "DestroyPipelineLayout",
    "CreateShaderModule",
    "DestroyShaderModule",
    "CreateGraphicsPipelines",
    "CreateComputePipelines",
    "DestroyPipeline",
    "CreateQueryPool",
    "DestroyQueryPool",
    "GetQueryPoolResults",
    "CmdResetQueryPool",
    "CmdWriteTimestamp2",
    "CmdPipelineBarrier2",
    "CmdBeginRendering",
    "CmdEndRendering",
    "CmdBindPipeline",
    "CmdBindDescriptorSets",
    "CmdPushConstants",
    "CmdSetViewport",
    "CmdSetScissor",
    "CmdDraw",
    "CmdDrawIndexed",
    "CmdBindIndexBuffer",
    "CmdSetCullMode",
    "CmdCopyBufferToImage2",
    "CmdDispatch",
    "CmdBlitImage2",
    "CmdCopyImageToBuffer2",
};
const window_names = .{ "CreateSwapchainKHR", "DestroySwapchainKHR", "GetSwapchainImagesKHR", "AcquireNextImageKHR", "QueuePresentKHR" };

fn Table(comptime names: anytype) type {
    var types: [names.len]type = undefined;
    var fields: [names.len][]const u8 = undefined;
    for (names, 0..) |n, i| {
        types[i] = Fn(n);
        fields[i] = n;
    }
    return @Struct(.auto, null, &fields, &types, &@splat(.{}));
}
pub var in: Table(instance_names) = undefined;
pub var dev: Table(device_names) = undefined;
pub var win: Table(window_names) = undefined;

pub fn check(r: c.VkResult) !void {
    if (r == c.VK_SUCCESS or r == c.VK_SUBOPTIMAL_KHR) return;
    std.log.err("Vulkan error {d}", .{r});
    return switch (r) {
        c.VK_ERROR_OUT_OF_DATE_KHR => error.OutOfDate,
        c.VK_ERROR_DEVICE_LOST => error.GpuLost,
        c.VK_ERROR_OUT_OF_DEVICE_MEMORY, c.VK_ERROR_OUT_OF_HOST_MEMORY => error.OutOfMemory,
        else => error.Vulkan,
    };
}

/// A list that the CPU and the GPU both see.
pub fn Buffer(comptime T: type) type {
    return struct { handle: c.VkBuffer, memory: c.VkDeviceMemory, address: At(T), items: []T };
}
pub const Image = struct { handle: c.VkImage, memory: c.VkDeviceMemory, view: c.VkImageView, width: u32, height: u32, format: c.VkFormat };

pub const Gpu = struct {
    instance: c.VkInstance,
    surface: c.VkSurfaceKHR = null,
    physical: c.VkPhysicalDevice,
    device: c.VkDevice,
    queue: c.VkQueue,
    family: u32,
    memory: c.VkPhysicalDeviceMemoryProperties,
    name: [256]u8,
    /// For work outside of any picture.
    pool: c.VkCommandPool,
    cmd: c.VkCommandBuffer,
    /// Nanoseconds per timestamp step.
    clock: f32,
    ray_queries: bool,
    /// Its own memory and plenty of speed, not a small one inside the CPU.
    strong: bool,

    /// `wanted` is part of a GPU's name, or empty for the strongest one. Without a window we only draw to images.
    pub fn init(window: ?*c.SDL_Window, wanted: []const u8) !Gpu {
        const library = c.SDL_LoadObject(if (@import("builtin").os.tag == .windows) "vulkan-1.dll" else "libvulkan.so.1") orelse return error.NoVulkan;
        const getInstance: Fn("GetInstanceProcAddr") = @ptrCast(c.SDL_LoadFunction(library, "vkGetInstanceProcAddr") orelse return error.NoVulkan);
        const create: Fn("CreateInstance") = @ptrCast(getInstance(null, "vkCreateInstance") orelse return error.NoVulkan);

        var extension_count: u32 = 0;
        const extensions = if (window != null) c.SDL_Vulkan_GetInstanceExtensions(&extension_count) else null;
        const app = c.VkApplicationInfo{ .sType = c.VK_STRUCTURE_TYPE_APPLICATION_INFO, .pEngineName = "kengi", .apiVersion = c.VK_API_VERSION_1_3 };
        var instance: c.VkInstance = null;
        try check(create(&.{
            .sType = c.VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO,
            .pApplicationInfo = &app,
            .enabledExtensionCount = extension_count,
            .ppEnabledExtensionNames = @ptrCast(extensions),
        }, null, &instance));
        inline for (instance_names) |n| {
            if (getInstance(instance, "vk" ++ n)) |f| @field(in, n) = @ptrCast(f) else if (window != null) return error.NoVulkan;
        }

        var g: Gpu = undefined;
        g.instance = instance;
        g.surface = null;
        if (window) |w| if (!c.SDL_Vulkan_CreateSurface(w, instance, null, &g.surface)) return error.NoSurface;
        try g.choose(wanted);
        try g.open(window != null);
        return g;
    }

    fn choose(self: *Gpu, wanted: []const u8) !void {
        var list: [16]c.VkPhysicalDevice = undefined;
        var n: u32 = list.len;
        try check(in.EnumeratePhysicalDevices(self.instance, &n, &list));
        var best: i32 = -1;
        for (list[0..n]) |p| {
            var props = c.VkPhysicalDeviceProperties2{ .sType = c.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2 };
            in.GetPhysicalDeviceProperties2(p, &props);
            const name = std.mem.sliceTo(&props.properties.deviceName, 0);
            var score: i32 = switch (props.properties.deviceType) {
                c.VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU => 3,
                c.VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU => 2,
                else => 1,
            };
            if (props.properties.apiVersion < c.VK_API_VERSION_1_3) continue;
            if (wanted.len > 0) score = if (std.ascii.findIgnoreCase(name, wanted) != null) 10 else continue;
            const family = self.familyOf(p) orelse continue;
            if (score <= best) continue;
            best = score;
            self.physical = p;
            self.family = family;
            self.strong = props.properties.deviceType == c.VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU;
            self.clock = props.properties.limits.timestampPeriod;
            self.name = @splat(0);
            @memcpy(self.name[0..name.len], name);
        }
        if (best < 0) return error.NoSuitableGpu;
    }

    fn familyOf(self: *Gpu, p: c.VkPhysicalDevice) ?u32 {
        var list: [32]c.VkQueueFamilyProperties = undefined;
        var n: u32 = list.len;
        in.GetPhysicalDeviceQueueFamilyProperties(p, &n, &list);
        const need = c.VK_QUEUE_GRAPHICS_BIT | c.VK_QUEUE_COMPUTE_BIT;
        for (list[0..n], 0..) |f, i| {
            if (f.queueFlags & need != need) continue;
            var can_show: c.VkBool32 = 1;
            if (self.surface != null) _ = in.GetPhysicalDeviceSurfaceSupportKHR(p, @intCast(i), self.surface, &can_show);
            if (can_show != 0) return @intCast(i);
        }
        return null;
    }

    fn open(self: *Gpu, windowed: bool) !void {
        var found: [512]c.VkExtensionProperties = undefined;
        var n: u32 = found.len;
        _ = in.EnumerateDeviceExtensionProperties(self.physical, null, &n, &found);

        const Has = struct {
            fn has(list: []c.VkExtensionProperties, name: []const u8) bool {
                for (list) |*e| if (std.mem.eql(u8, std.mem.sliceTo(&e.extensionName, 0), name)) return true;
                return false;
            }
        };
        self.ray_queries = Has.has(found[0..n], "VK_KHR_ray_query") and Has.has(found[0..n], "VK_KHR_acceleration_structure");

        var v13 = c.VkPhysicalDeviceVulkan13Features{
            .sType = c.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_3_FEATURES,
            .synchronization2 = 1,
            .dynamicRendering = 1,
        };
        var v12 = c.VkPhysicalDeviceVulkan12Features{
            .sType = c.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES,
            .pNext = &v13,
            .bufferDeviceAddress = 1,
            .scalarBlockLayout = 1,
            .hostQueryReset = 1,
            .descriptorIndexing = 1,
            .runtimeDescriptorArray = 1,
            .descriptorBindingPartiallyBound = 1,
            .shaderSampledImageArrayNonUniformIndexing = 1,
        };
        var v11 = c.VkPhysicalDeviceVulkan11Features{
            .sType = c.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_1_FEATURES,
            .pNext = &v12,
            .shaderDrawParameters = 1,
        };
        const features = c.VkPhysicalDeviceFeatures2{
            .sType = c.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2,
            .pNext = &v11,
            .features = .{
                .shaderInt64 = 1,
                .shaderStorageImageWriteWithoutFormat = 1,
                .depthClamp = 1,
                .samplerAnisotropy = 1,
                .textureCompressionBC = 1,
            },
        };

        const names = [_][*c]const u8{"VK_KHR_swapchain"};
        const priority: f32 = 1;
        const queue = c.VkDeviceQueueCreateInfo{
            .sType = c.VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO,
            .queueFamilyIndex = self.family,
            .queueCount = 1,
            .pQueuePriorities = &priority,
        };
        try check(in.CreateDevice(self.physical, &.{
            .sType = c.VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO,
            .pNext = &features,
            .queueCreateInfoCount = 1,
            .pQueueCreateInfos = &queue,
            .enabledExtensionCount = if (windowed) 1 else 0,
            .ppEnabledExtensionNames = &names,
        }, null, &self.device));
        inline for (device_names) |f| @field(dev, f) = @ptrCast(in.GetDeviceProcAddr(self.device, "vk" ++ f) orelse return error.OldDriver);
        if (windowed) inline for (window_names) |f| {
            @field(win, f) = @ptrCast(in.GetDeviceProcAddr(self.device, "vk" ++ f) orelse return error.OldDriver);
        };
        dev.GetDeviceQueue(self.device, self.family, 0, &self.queue);
        in.GetPhysicalDeviceMemoryProperties(self.physical, &self.memory);
        self.pool, self.cmd = try self.commands();
    }

    /// A place for commands, and the one list of commands in it.
    pub fn commands(self: *Gpu) !struct { c.VkCommandPool, c.VkCommandBuffer } {
        var pool: c.VkCommandPool = null;
        try check(dev.CreateCommandPool(self.device, &.{
            .sType = c.VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO,
            .queueFamilyIndex = self.family,
        }, null, &pool));
        var cmd: c.VkCommandBuffer = null;
        try check(dev.AllocateCommandBuffers(self.device, &.{
            .sType = c.VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO,
            .commandPool = pool,
            .level = c.VK_COMMAND_BUFFER_LEVEL_PRIMARY,
            .commandBufferCount = 1,
        }, &cmd));
        return .{ pool, cmd };
    }

    pub fn semaphore(self: *Gpu) !c.VkSemaphore {
        var s: c.VkSemaphore = null;
        try check(dev.CreateSemaphore(self.device, &.{ .sType = c.VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO }, null, &s));
        return s;
    }

    /// Commands that run on their own, once the GPU has nothing else to do. `finish` runs them.
    pub fn alone(self: *Gpu) !c.VkCommandBuffer {
        _ = dev.DeviceWaitIdle(self.device);
        try check(dev.ResetCommandPool(self.device, self.pool, 0));
        try check(dev.BeginCommandBuffer(self.cmd, &.{ .sType = c.VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO }));
        return self.cmd;
    }

    /// Runs what was given to `alone`, and returns when the GPU is done.
    pub fn finish(self: *Gpu) !void {
        try check(dev.EndCommandBuffer(self.cmd));
        const work = c.VkCommandBufferSubmitInfo{ .sType = c.VK_STRUCTURE_TYPE_COMMAND_BUFFER_SUBMIT_INFO, .commandBuffer = self.cmd };
        try check(dev.QueueSubmit2(self.queue, 1, &.{
            .sType = c.VK_STRUCTURE_TYPE_SUBMIT_INFO_2,
            .commandBufferInfoCount = 1,
            .pCommandBufferInfos = &work,
        }, null));
        _ = dev.DeviceWaitIdle(self.device);
    }

    pub fn deinit(self: *Gpu) void {
        _ = dev.DeviceWaitIdle(self.device);
        dev.DestroyCommandPool(self.device, self.pool, null);
        dev.DestroyDevice(self.device, null);
        if (self.surface != null) in.DestroySurfaceKHR(self.instance, self.surface, null);
        in.DestroyInstance(self.instance, null);
    }

    fn allocate(self: *Gpu, need: c.VkMemoryRequirements, wishes: []const u32) !c.VkDeviceMemory {
        for (wishes) |wish| for (self.memory.memoryTypes[0..self.memory.memoryTypeCount], 0..) |t, i| {
            if (need.memoryTypeBits >> @intCast(i) & 1 == 0 or t.propertyFlags & wish != wish) continue;
            const flags = c.VkMemoryAllocateFlagsInfo{
                .sType = c.VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_FLAGS_INFO,
                .flags = c.VK_MEMORY_ALLOCATE_DEVICE_ADDRESS_BIT,
            };
            var m: c.VkDeviceMemory = null;
            if (dev.AllocateMemory(self.device, &.{
                .sType = c.VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO,
                .pNext = &flags,
                .allocationSize = need.size,
                .memoryTypeIndex = @intCast(i),
            }, null, &m) == c.VK_SUCCESS) return m;
        };
        return error.OutOfMemory;
    }

    /// Room for `count` items that the CPU writes and the GPU reads, or the other way round when `reading`.
    pub fn buffer(self: *Gpu, comptime T: type, count: usize, reading: bool) !Buffer(T) {
        var b: Buffer(T) = undefined;
        const size = count * @sizeOf(T);
        const usage = c.VK_BUFFER_USAGE_STORAGE_BUFFER_BIT | c.VK_BUFFER_USAGE_INDEX_BUFFER_BIT | c.VK_BUFFER_USAGE_SHADER_DEVICE_ADDRESS_BIT | c.VK_BUFFER_USAGE_TRANSFER_DST_BIT | c.VK_BUFFER_USAGE_TRANSFER_SRC_BIT;
        try check(dev.CreateBuffer(self.device, &.{ .sType = c.VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, .size = size, .usage = usage }, null, &b.handle));
        var need: c.VkMemoryRequirements = undefined;
        dev.GetBufferMemoryRequirements(self.device, b.handle, &need);
        const both = c.VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | c.VK_MEMORY_PROPERTY_HOST_COHERENT_BIT;
        b.memory = try self.allocate(need, if (reading) &.{ both | c.VK_MEMORY_PROPERTY_HOST_CACHED_BIT, both } else &.{ both | c.VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT, both });
        try check(dev.BindBufferMemory(self.device, b.handle, b.memory, 0));
        var p: ?*anyopaque = null;
        try check(dev.MapMemory(self.device, b.memory, 0, size, 0, &p));
        b.items = @as([*]T, @ptrCast(@alignCast(p.?)))[0..count];
        b.address = @fromBackingInt(dev.GetBufferDeviceAddress(self.device, &.{ .sType = c.VK_STRUCTURE_TYPE_BUFFER_DEVICE_ADDRESS_INFO, .buffer = b.handle }));
        return b;
    }

    /// A buffer that holds `items` from the start. There is always room for one, because Vulkan has no empty buffers.
    pub fn upload(self: *Gpu, comptime T: type, items: []const T) !Buffer(T) {
        const b = try self.buffer(T, @max(1, items.len), false);
        @memcpy(b.items[0..items.len], items);
        return b;
    }

    pub fn freeBuffer(self: *Gpu, b: anytype) void {
        dev.DestroyBuffer(self.device, b.handle, null);
        dev.FreeMemory(self.device, b.memory, null);
    }

    pub fn image(self: *Gpu, width: u32, height: u32, format: c.VkFormat, usage: u32, samples: u32) !Image {
        return self.imageWith(width, height, format, usage, samples, 1);
    }

    pub fn imageWith(self: *Gpu, width: u32, height: u32, format: c.VkFormat, usage: u32, samples: u32, levels: u32) !Image {
        var i: Image = .{ .handle = null, .memory = null, .view = null, .width = width, .height = height, .format = format };
        try check(dev.CreateImage(self.device, &.{
            .sType = c.VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO,
            .imageType = c.VK_IMAGE_TYPE_2D,
            .format = format,
            .extent = .{ .width = width, .height = height, .depth = 1 },
            .mipLevels = levels,
            .arrayLayers = 1,
            .samples = samples,
            .tiling = c.VK_IMAGE_TILING_OPTIMAL,
            .usage = usage,
        }, null, &i.handle));
        var need: c.VkMemoryRequirements = undefined;
        dev.GetImageMemoryRequirements(self.device, i.handle, &need);
        i.memory = try self.allocate(need, &.{c.VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT});
        try check(dev.BindImageMemory(self.device, i.handle, i.memory, 0));
        try check(dev.CreateImageView(self.device, &.{
            .sType = c.VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO,
            .image = i.handle,
            .viewType = c.VK_IMAGE_VIEW_TYPE_2D,
            .format = format,
            .subresourceRange = whole(format),
        }, null, &i.view));
        return i;
    }

    pub fn freeImage(self: *Gpu, i: Image) void {
        dev.DestroyImageView(self.device, i.view, null);
        dev.DestroyImage(self.device, i.handle, null);
        dev.FreeMemory(self.device, i.memory, null);
    }
};

pub fn whole(format: c.VkFormat) c.VkImageSubresourceRange {
    return .{
        .aspectMask = if (format == c.VK_FORMAT_D32_SFLOAT) c.VK_IMAGE_ASPECT_DEPTH_BIT else c.VK_IMAGE_ASPECT_COLOR_BIT,
        .levelCount = c.VK_REMAINING_MIP_LEVELS,
        .layerCount = 1,
    };
}

/// Everything written before is finished and visible, and the image has the new layout. This waits for more than
/// strictly needed, which costs little with a handful of passes and rules out a whole class of mistakes.
pub fn barrier(cmd: c.VkCommandBuffer, handle: c.VkImage, format: c.VkFormat, from: c.VkImageLayout, to: c.VkImageLayout) void {
    const b = c.VkImageMemoryBarrier2{
        .sType = c.VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER_2,
        .srcStageMask = c.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT,
        .srcAccessMask = c.VK_ACCESS_2_MEMORY_WRITE_BIT,
        .dstStageMask = c.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT,
        .dstAccessMask = c.VK_ACCESS_2_MEMORY_READ_BIT | c.VK_ACCESS_2_MEMORY_WRITE_BIT,
        .oldLayout = from,
        .newLayout = to,
        .srcQueueFamilyIndex = c.VK_QUEUE_FAMILY_IGNORED,
        .dstQueueFamilyIndex = c.VK_QUEUE_FAMILY_IGNORED,
        .image = handle,
        .subresourceRange = whole(format),
    };
    dev.CmdPipelineBarrier2(cmd, &.{ .sType = c.VK_STRUCTURE_TYPE_DEPENDENCY_INFO, .imageMemoryBarrierCount = 1, .pImageMemoryBarriers = &b });
}

/// Everything drawn into the image before is finished, and it can be read.
pub fn ready(cmd: c.VkCommandBuffer, i: Image) void {
    barrier(cmd, i.handle, i.format, general, general);
}

/// The image is about to be drawn from scratch.
pub fn forget(cmd: c.VkCommandBuffer, i: Image) void {
    barrier(cmd, i.handle, i.format, c.VK_IMAGE_LAYOUT_UNDEFINED, general);
}

/// Everything written to buffers before is finished and visible to whatever comes next.
pub fn sync(cmd: c.VkCommandBuffer) void {
    const b = c.VkMemoryBarrier2{
        .sType = c.VK_STRUCTURE_TYPE_MEMORY_BARRIER_2,
        .srcStageMask = c.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT,
        .srcAccessMask = c.VK_ACCESS_2_MEMORY_WRITE_BIT,
        .dstStageMask = c.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT,
        .dstAccessMask = c.VK_ACCESS_2_MEMORY_READ_BIT | c.VK_ACCESS_2_MEMORY_WRITE_BIT,
    };
    dev.CmdPipelineBarrier2(cmd, &.{ .sType = c.VK_STRUCTURE_TYPE_DEPENDENCY_INFO, .memoryBarrierCount = 1, .pMemoryBarriers = &b });
}

/// Runs a compute shader. What it writes can be used by whatever comes next.
pub fn compute(cmd: c.VkCommandBuffer, pipeline: c.VkPipeline, x: u32, y: u32) void {
    dev.CmdBindPipeline(cmd, c.VK_PIPELINE_BIND_POINT_COMPUTE, pipeline);
    dev.CmdDispatch(cmd, x, y, 1);
    sync(cmd);
}

/// What is drawn next uses this.
pub fn use(cmd: c.VkCommandBuffer, pipeline: c.VkPipeline) void {
    dev.CmdBindPipeline(cmd, c.VK_PIPELINE_BIND_POINT_GRAPHICS, pipeline);
}
