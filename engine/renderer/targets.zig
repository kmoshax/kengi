const vk = @import("vulkan");
const drawing = @import("drawing");
const Bindings = @import("drawing").Bindings;
const c = vk.c;

const depth_format = drawing.depth_format;

const drawn = c.VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT;
const drawn_depth = c.VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT;
const read = c.VK_IMAGE_USAGE_SAMPLED_BIT;
const computed = c.VK_IMAGE_USAGE_STORAGE_BIT;
const copied = c.VK_IMAGE_USAGE_TRANSFER_SRC_BIT;

/// How large the images are that one picture goes through.
pub const Size = struct {
    width: u32,
    height: u32,
    /// All but the last one may be smaller than the screen, for a GPU that cannot keep up. So much of it, from 0 to 1.
    share: f32 = 1,

    pub fn inner(self: Size) [2]u32 {
        return .{ part(self.width, self.share), part(self.height, self.share) };
    }

    fn part(full: u32, share: f32) u32 {
        return @max(16, @as(u32, @intFromFloat(@as(f32, @floatFromInt(full)) * share)));
    }
};

/// The images that one picture goes through.
pub const Targets = struct {
    /// Of the screen.
    width: u32,
    height: u32,
    share: f32,
    /// Of all that comes before it.
    inner: [2]u32,

    /// As in `drawing.solid_formats`. The last one holds all light in the end.
    solid: [solid_count]vk.Image,
    depth: vk.Image,
    /// The light before anything was drawn that lets it shine through, if a piece of the world reads it.
    behind: ?vk.Image,
    /// What falls before everything else, if there is any weather.
    falling: ?vk.Image,
    /// How open places are to their surroundings, and the sunlight in the air, at half size.
    air: vk.Image,
    /// What shines, each a quarter the size of the last.
    glow: [3]vk.Image,
    /// All pictures so far in one, and the same without the newest one. They change places after each picture.
    gathered: [2]vk.Image,
    /// The finished colours, if they have to be made larger for the screen.
    finished: ?vk.Image,
    screen: vk.Image,

    const solid_count = drawing.solid_formats.len;

    pub fn init(gpu: *vk.Gpu, size: Size, looks_behind: bool, has_weather: bool) !Targets {
        const inner = size.inner();
        const full: vk.Image.Settings = .{ .width = inner[0], .height = inner[1], .format = drawing.hdr_format, .usage = 0 };
        var solid: [solid_count]vk.Image = undefined;
        for (&solid, drawing.solid_formats, 0..) |*image, format, place| {
            const is_light = place == solid_count - 1;
            const usage: u32 = if (is_light) drawn | read | computed else drawn | read;
            image.* = try .init(gpu, with(full, .{ .format = format, .usage = usage }));
        }
        return .{
            .width = size.width,
            .height = size.height,
            .share = size.share,
            .inner = inner,
            .solid = solid,
            .depth = try .init(gpu, with(full, .{ .usage = drawn_depth | read, .format = depth_format })),
            .behind = if (looks_behind) try .init(gpu, with(full, .{ .usage = computed | read })) else null,
            .falling = if (has_weather) try .init(gpu, with(full, .{ .usage = drawn | read })) else null,
            .air = try .init(gpu, smaller(full, 2)),
            .glow = .{
                try .init(gpu, smaller(full, 4)),
                try .init(gpu, smaller(full, 16)),
                try .init(gpu, smaller(full, 64)),
            },
            .finished = if (size.share < 1) try .init(gpu, with(full, .{ .usage = computed | read, .format = drawing.screen_format })) else null,
            .screen = try .init(gpu, with(full, .{ .width = size.width, .height = size.height, .usage = computed | copied | drawn, .format = drawing.screen_format, .drawn_format = drawing.screen_drawn_format })),
            .gathered = .{ try .init(gpu, with(full, .{ .usage = computed | read })), try .init(gpu, with(full, .{ .usage = computed | read })) },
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

    pub fn moved(self: *const Targets) vk.Image {
        return self.solid[solid_count - 2];
    }

    /// All light that comes to the eye.
    pub fn hdr(self: *const Targets) vk.Image {
        return self.solid[solid_count - 1];
    }

    fn always(self: *const Targets) [solid_count + 6]vk.Image {
        return self.solid ++ .{ self.depth, self.air, self.screen } ++ self.glow;
    }

    pub fn free(self: *const Targets, gpu: *vk.Gpu) void {
        for (self.always() ++ self.gathered) |image| image.free(gpu);
        if (self.behind) |behind| behind.free(gpu);
        if (self.falling) |falling| falling.free(gpu);
        if (self.finished) |finished| finished.free(gpu);
    }

    /// Before anything can be drawn to them. Only what was gathered goes from one picture to the next.
    pub fn discard(self: *const Targets, commands: c.VkCommandBuffer, keeps_gathered: bool) void {
        for (self.always()) |image| vk.discard(commands, image);
        if (!keeps_gathered) for (self.gathered) |image| vk.discard(commands, image);
        if (self.behind) |behind| vk.discard(commands, behind);
        if (self.falling) |falling| vk.discard(commands, falling);
        if (self.finished) |finished| vk.discard(commands, finished);
    }

    /// Tells the shaders which number stands for which image.
    pub fn bind(self: *const Targets, bindings: *Bindings, shadow: vk.Image, sky: vk.Image) void {
        // Every place holds something, even where nobody looks.
        const behind = self.behind orelse self.hdr();
        bindings.setImages(.init(.{
            .hdr = self.hdr(),
            .shadow_map = shadow,
            .depth = self.depth,
            .color_read = self.solid[0],
            .nature_read = self.solid[1],
            .facing_read = self.solid[2],
            .moved_read = self.solid[3],
            .air_read = self.air,
            .glow_read = self.glow[0],
            .glow_wide_read = self.glow[1],
            .glow_widest_read = self.glow[2],
            .behind = behind,
            .sky_read = sky,
            .gathered_read = self.gathered[0],
            .other_gathered_read = self.gathered[1],
            .falling_read = self.falling orelse self.hdr(),
            .finished_read = self.finished orelse self.hdr(),
        }), .init(.{
            .screen = self.screen,
            .hdr_written = self.hdr(),
            .air_written = self.air,
            .glow_written = self.glow[0],
            .glow_wide_written = self.glow[1],
            .glow_widest_written = self.glow[2],
            .behind_written = behind,
            .sky_written = sky,
            .gathered_written = self.gathered[0],
            .other_gathered_written = self.gathered[1],
            .finished_written = self.finished orelse self.screen,
        }));
    }
};
