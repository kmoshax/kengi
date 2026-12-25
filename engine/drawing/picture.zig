const std = @import("std");
const vk = @import("vulkan");
const c = vk.c;

const max_levels = 14;

/// A picture for things to wear. Every level of it is in `bytes`, the largest first.
pub const Picture = struct {
    width: u32,
    height: u32,
    levels: u32,
    format: Format,
    bytes: []const u8,

    /// Copies it to the GPU.
    pub fn upload(self: Picture, gpu: *vk.Gpu) !vk.Image {
        const pixels: vk.Buffer(u8) = try .with(gpu, self.bytes);
        defer pixels.free(gpu);
        const image: vk.Image = try .init(gpu, .{
            .width = self.width,
            .height = self.height,
            .format = self.format.vulkan(),
            .usage = c.VK_IMAGE_USAGE_SAMPLED_BIT | c.VK_IMAGE_USAGE_TRANSFER_DST_BIT,
            .levels = self.levels,
        });
        errdefer image.free(gpu);

        const commands = try gpu.beginAlone();
        const copied = copyLevels(commands, pixels.handle, image, self.format, self.levels);
        std.debug.assert(copied == self.bytes.len);
        try gpu.runAlone();
        return image;
    }
};

/// A picture that shaders work out again and again. They write every level of it into `pixels`, the largest first.
pub const Painting = struct {
    image: vk.Image,
    pixels: vk.Buffer(u8),
    levels: u32,

    const format: Format = .four_numbers;

    pub fn init(gpu: *vk.Gpu, side: u32, levels: u32) !Painting {
        var size: u64 = 0;
        for (0..levels) |level| size += format.size(side >> @intCast(level), side >> @intCast(level));
        const pixels: vk.Buffer(u8) = try .init(gpu, size, .gpu);
        errdefer pixels.free(gpu);
        const image: vk.Image = try .init(gpu, .{
            .width = side,
            .height = side,
            .format = format.vulkan(),
            .usage = c.VK_IMAGE_USAGE_SAMPLED_BIT | c.VK_IMAGE_USAGE_TRANSFER_DST_BIT,
            .levels = levels,
        });
        return .{ .image = image, .pixels = pixels, .levels = levels };
    }

    /// Whoever numbered the image frees that.
    pub fn free(self: Painting, gpu: *vk.Gpu) void {
        self.pixels.free(gpu);
    }

    /// From here on the shaders read what is in `pixels` now.
    pub fn show(self: *const Painting, commands: c.VkCommandBuffer) void {
        _ = copyLevels(commands, self.pixels.handle, self.image, format, self.levels);
    }
};

/// Gives how many bytes that were.
fn copyLevels(commands: c.VkCommandBuffer, from: c.VkBuffer, image: vk.Image, format: Format, levels: u32) u64 {
    var regions: [max_levels]c.VkBufferImageCopy2 = undefined;
    var at: u64 = 0;
    for (regions[0..levels], 0..) |*region, level| {
        const width = @max(1, image.width >> @intCast(level));
        const height = @max(1, image.height >> @intCast(level));
        region.* = .{
            .sType = c.VK_STRUCTURE_TYPE_BUFFER_IMAGE_COPY_2,
            .bufferOffset = at,
            .imageSubresource = .{ .aspectMask = c.VK_IMAGE_ASPECT_COLOR_BIT, .mipLevel = @intCast(level), .layerCount = 1 },
            .imageExtent = .{ .width = width, .height = height, .depth = 1 },
        };
        at += format.size(width, height);
    }

    vk.discard(commands, image);
    vk.device.CmdCopyBufferToImage2(commands, &.{
        .sType = c.VK_STRUCTURE_TYPE_COPY_BUFFER_TO_IMAGE_INFO_2,
        .srcBuffer = from,
        .dstImage = image.handle,
        .dstImageLayout = vk.general,
        .regionCount = levels,
        .pRegions = &regions,
    });
    vk.finishWriting(commands, image);
    return at;
}

pub const Format = enum {
    gray,
    packed_colors,
    packed_numbers,
    /// Two numbers.
    packed_pairs,
    /// Of 16 bits each.
    four_numbers,

    fn vulkan(self: Format) c.VkFormat {
        return switch (self) {
            .gray => c.VK_FORMAT_R8_UNORM,
            .packed_colors => c.VK_FORMAT_BC7_SRGB_BLOCK,
            .packed_numbers => c.VK_FORMAT_BC7_UNORM_BLOCK,
            .packed_pairs => c.VK_FORMAT_BC5_UNORM_BLOCK,
            .four_numbers => c.VK_FORMAT_R16G16B16A16_SFLOAT,
        };
    }

    /// In bytes. Packed pictures store squares of 4 by 4 pixels in 16 bytes.
    fn size(self: Format, width: u32, height: u32) u64 {
        return switch (self) {
            .gray => @as(u64, width) * height,
            .packed_colors, .packed_numbers, .packed_pairs => @as(u64, (width + 3) / 4) * ((height + 3) / 4) * 16,
            .four_numbers => @as(u64, width) * height * 8,
        };
    }
};
