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

        var regions: [max_levels]c.VkBufferImageCopy2 = undefined;
        const commands = try gpu.beginAlone();
        vk.discard(commands, image);
        vk.device.CmdCopyBufferToImage2(commands, &.{
            .sType = c.VK_STRUCTURE_TYPE_COPY_BUFFER_TO_IMAGE_INFO_2,
            .srcBuffer = pixels.handle,
            .dstImage = image.handle,
            .dstImageLayout = vk.general,
            .regionCount = self.levels,
            .pRegions = self.writeRegions(&regions),
        });
        vk.finishWriting(commands, image);
        try gpu.runAlone();
        return image;
    }

    /// Where each level is in `bytes`.
    fn writeRegions(self: Picture, out: *[max_levels]c.VkBufferImageCopy2) [*]const c.VkBufferImageCopy2 {
        var at: u64 = 0;
        for (out[0..self.levels], 0..) |*region, level| {
            const width = @max(1, self.width >> @intCast(level));
            const height = @max(1, self.height >> @intCast(level));
            region.* = .{
                .sType = c.VK_STRUCTURE_TYPE_BUFFER_IMAGE_COPY_2,
                .bufferOffset = at,
                .imageSubresource = .{ .aspectMask = c.VK_IMAGE_ASPECT_COLOR_BIT, .mipLevel = @intCast(level), .layerCount = 1 },
                .imageExtent = .{ .width = width, .height = height, .depth = 1 },
            };
            at += self.format.size(width, height);
        }
        std.debug.assert(at == self.bytes.len);
        return out;
    }
};

pub const Format = enum {
    gray,
    packed_colors,
    packed_numbers,
    /// Two numbers.
    packed_pairs,

    fn vulkan(self: Format) c.VkFormat {
        return switch (self) {
            .gray => c.VK_FORMAT_R8_UNORM,
            .packed_colors => c.VK_FORMAT_BC7_SRGB_BLOCK,
            .packed_numbers => c.VK_FORMAT_BC7_UNORM_BLOCK,
            .packed_pairs => c.VK_FORMAT_BC5_UNORM_BLOCK,
        };
    }

    /// In bytes. Packed pictures store squares of 4 by 4 pixels in 16 bytes.
    fn size(self: Format, width: u32, height: u32) u64 {
        if (self == .gray) return @as(u64, width) * height;
        return @as(u64, (width + 3) / 4) * ((height + 3) / 4) * 16;
    }
};
