//! What every shader can reach: the images of one picture, the pictures on things, and how they are read.
const std = @import("std");
const gpu = @import("shaders");
const pack = @import("scene");
const vk = @import("vulkan");
const c = vk.c;
const dev = &vk.dev;

const places = gpu.picture_places;
const max_pictures = 1024;

/// Numbered as in shaders/frame.slang.
const slot = struct {
    const read = 0;
    const written = 1;
    const smooth = 2;
    const compare = 3;
    const pictures = 4;
    const tiled = 5;
};

/// Every level of it is in `bytes`, the largest first.
pub const Picture = struct {
    width: u32,
    height: u32,
    levels: u32,
    format: Format,
    bytes: []const u8,

    pub const Format = enum {
        gray,
        packed_colors,
        packed_numbers,

        fn vulkan(self: Format) c.VkFormat {
            return switch (self) {
                .gray => c.VK_FORMAT_R8_UNORM,
                .packed_colors => c.VK_FORMAT_BC7_SRGB_BLOCK,
                .packed_numbers => c.VK_FORMAT_BC7_UNORM_BLOCK,
            };
        }

        /// How many pixels each way are stored together.
        fn side(self: Format) u32 {
            return if (self == .gray) 1 else 4;
        }

        /// How many bytes that takes.
        fn bytes(self: Format) u32 {
            return if (self == .gray) 1 else 16;
        }
    };
};

pub const Bindings = struct {
    set_layout: c.VkDescriptorSetLayout = null,
    pool: c.VkDescriptorPool = null,
    set: c.VkDescriptorSet = null,
    layout: c.VkPipelineLayout = null,
    pictures: std.ArrayList(vk.Image) = .empty,

    pub fn init(g: *vk.Gpu) !Bindings {
        const d = g.device;
        var b: Bindings = .{};
        var smooth: c.VkSampler = null;
        var compare: c.VkSampler = null;
        var sampler = c.VkSamplerCreateInfo{
            .sType = c.VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO,
            .magFilter = c.VK_FILTER_LINEAR,
            .minFilter = c.VK_FILTER_LINEAR,
            .addressModeU = c.VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE,
            .addressModeV = c.VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE,
            .addressModeW = c.VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE,
        };
        try vk.check(dev.CreateSampler(d, &sampler, null, &smooth));
        sampler.compareEnable = 1;
        sampler.compareOp = c.VK_COMPARE_OP_LESS_OR_EQUAL;
        try vk.check(dev.CreateSampler(d, &sampler, null, &compare));

        var tiled: c.VkSampler = null;
        sampler.compareEnable = 0;
        sampler.addressModeU = c.VK_SAMPLER_ADDRESS_MODE_REPEAT;
        sampler.addressModeV = c.VK_SAMPLER_ADDRESS_MODE_REPEAT;
        sampler.mipmapMode = c.VK_SAMPLER_MIPMAP_MODE_LINEAR;
        sampler.maxLod = c.VK_LOD_CLAMP_NONE;
        sampler.anisotropyEnable = 1;
        sampler.maxAnisotropy = if (g.strong) 8 else 2;
        try vk.check(dev.CreateSampler(d, &sampler, null, &tiled));

        const all = c.VK_SHADER_STAGE_ALL;
        const bindings = [_]c.VkDescriptorSetLayoutBinding{
            .{ .binding = slot.read, .descriptorType = c.VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE, .descriptorCount = places, .stageFlags = all },
            .{ .binding = slot.written, .descriptorType = c.VK_DESCRIPTOR_TYPE_STORAGE_IMAGE, .descriptorCount = places, .stageFlags = all },
            .{ .binding = slot.smooth, .descriptorType = c.VK_DESCRIPTOR_TYPE_SAMPLER, .descriptorCount = 1, .stageFlags = all, .pImmutableSamplers = &smooth },
            .{
                .binding = slot.compare,
                .descriptorType = c.VK_DESCRIPTOR_TYPE_SAMPLER,
                .descriptorCount = 1,
                .stageFlags = all,
                .pImmutableSamplers = &compare,
            },
            .{ .binding = slot.pictures, .descriptorType = c.VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE, .descriptorCount = max_pictures, .stageFlags = all },
            .{ .binding = slot.tiled, .descriptorType = c.VK_DESCRIPTOR_TYPE_SAMPLER, .descriptorCount = 1, .stageFlags = all, .pImmutableSamplers = &tiled },
        };
        // Only as many pictures as there are will be filled in.
        const holes = [bindings.len]c.VkDescriptorBindingFlags{ 0, 0, 0, 0, c.VK_DESCRIPTOR_BINDING_PARTIALLY_BOUND_BIT, 0 };
        const flags = c.VkDescriptorSetLayoutBindingFlagsCreateInfo{
            .sType = c.VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_BINDING_FLAGS_CREATE_INFO,
            .bindingCount = holes.len,
            .pBindingFlags = &holes,
        };
        try vk.check(dev.CreateDescriptorSetLayout(d, &.{
            .sType = c.VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO,
            .pNext = &flags,
            .bindingCount = bindings.len,
            .pBindings = &bindings,
        }, null, &b.set_layout));
        const sizes = [_]c.VkDescriptorPoolSize{
            .{ .type = c.VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE, .descriptorCount = places + max_pictures },
            .{ .type = c.VK_DESCRIPTOR_TYPE_STORAGE_IMAGE, .descriptorCount = places },
            .{ .type = c.VK_DESCRIPTOR_TYPE_SAMPLER, .descriptorCount = 3 },
        };
        try vk.check(dev.CreateDescriptorPool(d, &.{
            .sType = c.VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO,
            .maxSets = 1,
            .poolSizeCount = sizes.len,
            .pPoolSizes = &sizes,
        }, null, &b.pool));
        try vk.check(dev.AllocateDescriptorSets(d, &.{
            .sType = c.VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO,
            .descriptorPool = b.pool,
            .descriptorSetCount = 1,
            .pSetLayouts = &b.set_layout,
        }, &b.set));
        const range = c.VkPushConstantRange{ .stageFlags = all, .size = @sizeOf(gpu.Push) };
        try vk.check(dev.CreatePipelineLayout(d, &.{
            .sType = c.VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO,
            .setLayoutCount = 1,
            .pSetLayouts = &b.set_layout,
            .pushConstantRangeCount = 1,
            .pPushConstantRanges = &range,
        }, null, &b.layout));
        return b;
    }

    pub fn free(self: *Bindings, gpa: std.mem.Allocator, g: *vk.Gpu) void {
        for (self.pictures.items) |i| g.freeImage(i);
        self.pictures.deinit(gpa);
        dev.DestroyPipelineLayout(g.device, self.layout, null);
        dev.DestroyDescriptorPool(g.device, self.pool, null);
        dev.DestroyDescriptorSetLayout(g.device, self.set_layout, null);
    }

    /// For everything that `cmd` draws and computes.
    pub fn bind(self: *const Bindings, cmd: c.VkCommandBuffer) void {
        for ([_]u32{
            c.VK_PIPELINE_BIND_POINT_GRAPHICS,
            c.VK_PIPELINE_BIND_POINT_COMPUTE,
        }) |point| dev.CmdBindDescriptorSets(cmd, point, self.layout, 0, 1, &self.set, 0, null);
    }

    pub fn push(self: *const Bindings, cmd: c.VkCommandBuffer, what: gpu.Push) void {
        dev.CmdPushConstants(cmd, self.layout, c.VK_SHADER_STAGE_ALL, 0, @sizeOf(gpu.Push), &what);
    }

    /// Which image each number stands for. Places without a name of their own get the first one.
    pub fn setImages(self: *Bindings, g: *vk.Gpu, read: std.enums.EnumArray(gpu.Read, vk.Image), written: std.enums.EnumArray(gpu.Written, vk.Image)) void {
        var info: [2 * places]c.VkDescriptorImageInfo = undefined;
        var writes: [2 * places]c.VkWriteDescriptorSet = undefined;
        for (0..2 * places) |i| {
            const n = i % places;
            const reads = i < places;
            const image = if (reads) read.values[if (n < read.values.len) n else 0] else written.values[if (n < written.values.len) n else 0];
            info[i] = .{ .imageView = image.view, .imageLayout = vk.general };
            writes[i] = .{
                .sType = c.VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET,
                .dstSet = self.set,
                .dstBinding = if (reads) slot.read else slot.written,
                .dstArrayElement = @intCast(n),
                .descriptorCount = 1,
                .descriptorType = if (reads) c.VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE else c.VK_DESCRIPTOR_TYPE_STORAGE_IMAGE,
                .pImageInfo = &info[i],
            };
        }
        dev.UpdateDescriptorSets(g.device, writes.len, &writes, 0, null);
    }

    /// The shaders find it at the next number.
    pub fn addPicture(self: *Bindings, gpa: std.mem.Allocator, g: *vk.Gpu, t: Picture) !void {
        if (self.pictures.items.len == max_pictures) return error.TooManyPictures;
        const pixels = try g.upload(u8, t.bytes);
        defer g.freeBuffer(pixels);

        const side = t.format.side();
        const image = try g.imageWith(t.width, t.height, t.format.vulkan(), c.VK_IMAGE_USAGE_SAMPLED_BIT | c.VK_IMAGE_USAGE_TRANSFER_DST_BIT, 1, t.levels);
        errdefer g.freeImage(image);
        var regions: [14]c.VkBufferImageCopy2 = undefined;
        var at: u64 = 0;
        for (regions[0..t.levels], 0..) |*x, i| {
            const w = @max(1, t.width >> @intCast(i));
            const h = @max(1, t.height >> @intCast(i));
            x.* = .{
                .sType = c.VK_STRUCTURE_TYPE_BUFFER_IMAGE_COPY_2,
                .bufferOffset = at,
                .imageSubresource = .{ .aspectMask = c.VK_IMAGE_ASPECT_COLOR_BIT, .mipLevel = @intCast(i), .layerCount = 1 },
                .imageExtent = .{ .width = w, .height = h, .depth = 1 },
            };
            at += @as(u64, (w + side - 1) / side) * ((h + side - 1) / side) * t.format.bytes();
        }
        std.debug.assert(at == t.bytes.len);
        const cmd = try g.alone();
        vk.forget(cmd, image);
        dev.CmdCopyBufferToImage2(cmd, &.{
            .sType = c.VK_STRUCTURE_TYPE_COPY_BUFFER_TO_IMAGE_INFO_2,
            .srcBuffer = pixels.handle,
            .dstImage = image.handle,
            .dstImageLayout = vk.general,
            .regionCount = t.levels,
            .pRegions = &regions,
        });
        vk.ready(cmd, image);
        try g.finish();
        try self.pictures.append(gpa, image);
        const info = c.VkDescriptorImageInfo{ .imageView = image.view, .imageLayout = vk.general };
        dev.UpdateDescriptorSets(g.device, 1, &.{
            .sType = c.VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET,
            .dstSet = self.set,
            .dstBinding = slot.pictures,
            .dstArrayElement = @intCast(self.pictures.items.len - 1),
            .descriptorCount = 1,
            .descriptorType = c.VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE,
            .pImageInfo = &info,
        }, 0, null);
    }
};
