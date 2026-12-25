const vk = @import("vulkan");
const drawing = @import("drawing");
const Bindings = @import("drawing").Bindings;
const c = vk.c;

const hdr_format = drawing.hdr_format;
const depth_format = drawing.depth_format;

const drawn = c.VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT;
const drawn_depth = c.VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT;
const read = c.VK_IMAGE_USAGE_SAMPLED_BIT;
const computed = c.VK_IMAGE_USAGE_STORAGE_BIT;
const copied = c.VK_IMAGE_USAGE_TRANSFER_SRC_BIT;

/// The images that one picture goes through. They are as large as the picture.
pub const Targets = struct {
    width: u32,
    height: u32,

    /// What is drawn to first, with several samples for each pixel.
    color: vk.Image,
    depth: vk.Image,
    /// The same with one sample.
    hdr: vk.Image,
    far: vk.Image,
    /// The same before anything was drawn that lets it shine through, if a piece of the world reads it.
    behind: ?Behind,
    /// Contact shading and sunlight in the air, at half size.
    air: vk.Image,
    /// What shines, each a quarter the size of the last.
    glow: [3]vk.Image,
    /// The finished colours.
    screen: vk.Image,

    pub const Behind = struct { hdr: vk.Image, far: vk.Image };

    pub fn init(gpu: *vk.Gpu, width: u32, height: u32, samples: u32, looks_behind: bool) !Targets {
        const full: vk.Image.Settings = .{ .width = width, .height = height, .format = hdr_format, .usage = 0 };
        return .{
            .width = width,
            .height = height,
            .color = try .init(gpu, with(full, .{ .usage = drawn, .samples = samples })),
            .depth = try .init(gpu, with(full, .{ .usage = drawn_depth, .samples = samples, .format = depth_format })),
            .hdr = try .init(gpu, with(full, .{ .usage = drawn | read })),
            .far = try .init(gpu, with(full, .{ .usage = drawn_depth | read, .format = depth_format })),
            .behind = if (looks_behind) .{
                .hdr = try .init(gpu, with(full, .{ .usage = drawn | read })),
                .far = try .init(gpu, with(full, .{ .usage = drawn_depth | read, .format = depth_format })),
            } else null,
            .air = try .init(gpu, smaller(full, 2)),
            .glow = .{
                try .init(gpu, smaller(full, 4)),
                try .init(gpu, smaller(full, 16)),
                try .init(gpu, smaller(full, 64)),
            },
            .screen = try .init(gpu, with(full, .{ .usage = computed | copied | drawn, .format = drawing.screen_format, .drawn_format = drawing.screen_drawn_format })),
        };
    }

    fn with(settings: vk.Image.Settings, changes: anytype) vk.Image.Settings {
        var out = settings;
        inline for (@typeInfo(@TypeOf(changes)).@"struct".field_names) |name| @field(out, name) = @field(changes, name);
        return out;
    }

    /// For a compute shader to write and others to read.
    fn smaller(full: vk.Image.Settings, times: u32) vk.Image.Settings {
        return with(full, .{
            .width = (full.width + times - 1) / times,
            .height = (full.height + times - 1) / times,
            .usage = computed | read,
        });
    }

    fn always(self: *const Targets) [9]vk.Image {
        return .{ self.color, self.depth, self.hdr, self.far, self.air, self.screen } ++ self.glow;
    }

    pub fn free(self: *const Targets, gpu: *vk.Gpu) void {
        for (self.always()) |image| image.free(gpu);
        if (self.behind) |behind| {
            behind.hdr.free(gpu);
            behind.far.free(gpu);
        }
    }

    /// All of them are drawn from scratch in every picture.
    pub fn discard(self: *const Targets, commands: c.VkCommandBuffer) void {
        for (self.always()) |image| vk.discard(commands, image);
        if (self.behind) |behind| {
            vk.discard(commands, behind.hdr);
            vk.discard(commands, behind.far);
        }
    }

    /// Tells the shaders which number stands for which image.
    pub fn bind(self: *const Targets, gpu: *vk.Gpu, bindings: *Bindings, shadow: vk.Image, sky: vk.Image) void {
        bindings.setImages(gpu, .init(.{
            .hdr = self.hdr,
            .shadow_map = shadow,
            .depth = self.far,
            .air_read = self.air,
            .glow_read = self.glow[0],
            .glow_wide_read = self.glow[1],
            .glow_widest_read = self.glow[2],
            // Every place holds something, even where nobody looks.
            .behind = if (self.behind) |behind| behind.hdr else self.hdr,
            .behind_depth = if (self.behind) |behind| behind.far else self.far,
            .sky_read = sky,
        }), .init(.{
            .screen = self.screen,
            .air_written = self.air,
            .glow_written = self.glow[0],
            .glow_wide_written = self.glow[1],
            .glow_widest_written = self.glow[2],
            .sky_written = sky,
        }));
    }
};
