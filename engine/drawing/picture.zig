const std = @import("std");
const vk = @import("vulkan");
const c = vk.c;

/// A picture for things to wear. Every level of it is in `bytes`, the largest first.
pub const Picture = struct {
    width: u32,
    height: u32,
    levels: u32,
    format: Format,
    bytes: []const u8,

    /// Copies it to the GPU, where whatever is drawn next can use it.
    pub fn upload(self: Picture, gpu: *vk.Gpu) !vk.Image {
        const image: vk.Image = try .init(gpu, .{
            .width = self.width,
            .height = self.height,
            .format = self.format.vulkan(),
            .usage = c.VK_IMAGE_USAGE_SAMPLED_BIT | c.VK_IMAGE_USAGE_TRANSFER_DST_BIT,
            .levels = self.levels,
        });
        errdefer image.free(gpu);

        const levels: Levels = .of(self.format, self.width, self.height, self.levels);
        std.debug.assert(levels.bytes == self.bytes.len);
        try gpu.uploads.send(gpu, self.bytes, image, levels.regions[0..self.levels]);
        return image;
    }
};

/// A picture that shaders work out again and again. They write every level of it into `pixels`, the largest first.
pub const Painting = struct {
    image: vk.Image,
    pixels: vk.Buffer(u8),
    levels: Levels,

    const format: Format = .four_numbers;

    pub fn init(gpu: *vk.Gpu, side: u32, levels: u32) !Painting {
        const all: Levels = .of(format, side, side, levels);
        const pixels: vk.Buffer(u8) = try .init(gpu, all.bytes, .gpu);
        errdefer pixels.free(gpu);
        const image: vk.Image = try .init(gpu, .{
            .width = side,
            .height = side,
            .format = format.vulkan(),
            .usage = c.VK_IMAGE_USAGE_SAMPLED_BIT | c.VK_IMAGE_USAGE_TRANSFER_DST_BIT,
            .levels = levels,
        });
        return .{ .image = image, .pixels = pixels, .levels = all };
    }

    /// Whoever numbered the image frees that.
    pub fn free(self: Painting, gpu: *vk.Gpu) void {
        self.pixels.free(gpu);
    }

    /// From here on the shaders read what is in `pixels` now.
    pub fn show(self: *const Painting, commands: c.VkCommandBuffer) void {
        vk.fill(commands, self.image, self.pixels.handle, self.levels.regions[0..self.levels.count]);
    }
};

/// Where each level of a picture lies when they follow each other, the largest first.
const Levels = struct {
    regions: [vk.max_levels]c.VkBufferImageCopy2 = undefined,
    count: u32,
    bytes: u64 = 0,

    fn of(format: Format, width: u32, height: u32, count: u32) Levels {
        var self: Levels = .{ .count = count };
        for (self.regions[0..count], 0..) |*region, level| {
            const wide = @max(1, width >> @intCast(level));
            const high = @max(1, height >> @intCast(level));
            region.* = .{
                .sType = c.VK_STRUCTURE_TYPE_BUFFER_IMAGE_COPY_2,
                .bufferOffset = self.bytes,
                .imageSubresource = .{ .aspectMask = c.VK_IMAGE_ASPECT_COLOR_BIT, .mipLevel = @intCast(level), .layerCount = 1 },
                .imageExtent = .{ .width = wide, .height = high, .depth = 1 },
            };
            self.bytes += format.size(wide, high);
        }
        return self;
    }
};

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
