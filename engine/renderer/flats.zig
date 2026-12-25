//! Flat things over the finished picture. The letters of all fonts and the pictures of the game lie on the GPU from the beginning.
const std = @import("std");
const bridge = @import("bridge");
const drawing = @import("drawing");
const images = @import("images");
const outlines = @import("outlines");
const shaders = @import("shaders");
const vk = @import("vulkan");
const pass = @import("pass.zig");
const Shared = bridge.Shared;
const c = vk.c;

const Pipelines = drawing.Pipelines("flat", .{
    .all = drawing.Drawing{ .vertex = "flatVertex", .pixel = "flatPixel", .flat = true },
});

/// Where a picture has a relief, the light of the world falls on it. Red and green say where the surface looks, from left to right and from bottom
/// to top, and blue how rough it is. The fourth number is 0.5 for paint, less for metal and more for what shines by itself.
pub const Shown = struct { color: images.Picture, relief: ?images.Picture };

pub const Flats = struct {
    pipelines: Pipelines = .{},
    letters: Letters,
    /// Where the shaders find each picture of the game.
    picture_numbers: [bridge.max_pictures]u32 = @splat(0),
    relief_numbers: [bridge.max_pictures]u32 = @splat(0),

    pub fn init(
        gpa: std.mem.Allocator,
        gpu: *vk.Gpu,
        bindings: *drawing.Bindings,
        fonts: []const outlines.Font,
        pictures: []const Shown,
    ) !Flats {
        var self: Flats = .{ .letters = try .init(gpa, gpu, fonts) };
        for (pictures, 0..) |picture, i| {
            self.picture_numbers[i] = try hang(gpa, gpu, bindings, picture.color, .colors);
            if (picture.relief) |relief| self.relief_numbers[i] = try hang(gpa, gpu, bindings, relief, .numbers);
        }
        return self;
    }

    pub fn free(self: *const Flats, gpu: *vk.Gpu) void {
        self.pipelines.free(gpu);
        self.letters.free(gpu);
    }

    /// Takes what the game has said for this picture.
    pub fn describe(self: *const Flats, frame: *shaders.Frame, room: *drawing.Room, shared: *const Shared) !void {
        const overlay = &shared.overlay;
        frame.letters = self.letters.places();
        const flats = room.take(shaders.Flat, @min(overlay.flat_count, overlay.flats.len)) orelse return error.NoRoom;
        frame.flats = flats.address;
        for (flats.items, overlay.flats[0..flats.items.len]) |*flat, said| {
            flat.* = said;
            if (said.shape != .picture and said.shape != .band) continue;
            flat.number = self.picture_numbers[said.number];
            flat.relief = self.relief_numbers[said.number];
        }
        frame.flat_lamps = try copied(shaders.FlatLamp, room, overlay.lamps[0..overlay.lamp_count]);
        frame.flat_lamp_count = overlay.lamp_count;
        frame.drawn_shapes = .{
            .shapes = try copied(shaders.Outline, room, overlay.shapes[0..@min(overlay.shape_count, overlay.shapes.len)]),
            .bands = try copied(shaders.Band, room, overlay.bands[0..@min(overlay.band_count, overlay.bands.len)]),
            .curves = try copied(shaders.Curve, room, overlay.curves[0..@min(overlay.curve_count, overlay.curves.len)]),
        };
    }

    pub fn draw(self: *const Flats, commands: c.VkCommandBuffer, screen: vk.Image, count: u32) void {
        if (count == 0) return;
        pass.beginFlats(commands, screen);
        vk.use(commands, self.pipelines.get(.all));
        vk.device.CmdDraw(commands, 6, count, 0, 0);
        pass.end(commands, &.{screen});
    }
};

fn copied(comptime Item: type, room: *drawing.Room, items: []const Item) !shaders.At(Item) {
    const places = room.take(Item, items.len) orelse return error.NoRoom;
    @memcpy(places.items, items);
    return places.address;
}

/// Gives the number at which the shaders find it, with every smaller copy.
fn hang(gpa: std.mem.Allocator, gpu: *vk.Gpu, bindings: *drawing.Bindings, picture: images.Picture, holds: images.Texture.Holds) !u32 {
    const levels = std.math.log2_int(u32, @max(picture.width, picture.height)) + 1;
    const pixels = try images.exact.levelsOf(gpa, picture, levels, holds);
    defer gpa.free(pixels);
    const whole: drawing.Picture = .{
        .width = picture.width,
        .height = picture.height,
        .levels = levels,
        .format = .four_numbers,
        .bytes = std.mem.sliceAsBytes(pixels),
    };
    return bindings.add(gpa, try whole.upload(gpu));
}

/// Every letter of every font, one font after the other.
const Letters = struct {
    shapes: vk.Buffer(shaders.Outline),
    bands: vk.Buffer(shaders.Band),
    curves: vk.Buffer(shaders.Curve),

    fn init(gpa: std.mem.Allocator, gpu: *vk.Gpu, fonts: []const outlines.Font) !Letters {
        var shelf: outlines.Shelf = .{ .shapes = &.{}, .bands = &.{}, .curves = &.{} };
        defer inline for (.{ shelf.shapes, shelf.bands, shelf.curves }) |list| gpa.free(list);

        var letter_count: usize = 0;
        for (fonts) |font| letter_count += font.letter_count;
        shelf.shapes = try gpa.alloc(shaders.Outline, letter_count);
        shelf.bands = try gpa.alloc(shaders.Band, letter_count * bands_in_letter);
        shelf.curves = try gpa.alloc(shaders.Curve, letter_count * curves_in_letter);

        for (fonts) |*font| {
            shelf.addLetters(font);
            if (shelf.is_full) return error.FontTooLarge;
        }
        return .{
            .shapes = try .with(gpu, shelf.shapes[0..shelf.shape_count]),
            .bands = try .with(gpu, shelf.bands[0..shelf.band_count]),
            .curves = try .with(gpu, shelf.curves[0..shelf.curve_count]),
        };
    }

    /// On average, with room to spare. Only while they are being made.
    const bands_in_letter = 24;
    const curves_in_letter = 512;

    fn free(self: Letters, gpu: *vk.Gpu) void {
        inline for (.{ self.shapes, self.bands, self.curves }) |buffer| buffer.free(gpu);
    }

    fn places(self: Letters) shaders.Outlines {
        return .{ .shapes = self.shapes.address, .bands = self.bands.address, .curves = self.curves.address };
    }
};
