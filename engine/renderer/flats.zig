//! Flat things over the finished picture, and the letters of all fonts, which lie on the GPU from the beginning.
const std = @import("std");
const bridge = @import("bridge");
const drawing = @import("drawing");
const outlines = @import("outlines");
const shaders = @import("shaders");
const vk = @import("vulkan");
const pass = @import("pass.zig");
const Shared = bridge.Shared;
const c = vk.c;

const Pipelines = drawing.Pipelines("flat", .{
    .all = drawing.Drawing{ .vertex = "flatVertex", .pixel = "flatPixel", .flat = true },
});

pub const Flats = struct {
    pipelines: Pipelines = .{},
    letters: Letters,

    pub fn init(gpa: std.mem.Allocator, gpu: *const vk.Gpu, fonts: []const outlines.Font) !Flats {
        return .{ .letters = try .init(gpa, gpu, fonts) };
    }

    pub fn free(self: *const Flats, gpu: *const vk.Gpu) void {
        self.pipelines.free(gpu);
        self.letters.free(gpu);
    }

    /// Takes what the game has said for this picture.
    pub fn describe(self: *const Flats, frame: *shaders.Frame, room: *drawing.Room, shared: *const Shared) !void {
        const overlay = &shared.overlay;
        frame.letters = self.letters.places();
        frame.flats = try copied(shaders.Flat, room, overlay.flats[0..@min(overlay.flat_count, overlay.flats.len)]);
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

/// Every letter of every font, one font after the other.
const Letters = struct {
    shapes: vk.Buffer(shaders.Outline),
    bands: vk.Buffer(shaders.Band),
    curves: vk.Buffer(shaders.Curve),

    fn init(gpa: std.mem.Allocator, gpu: *const vk.Gpu, fonts: []const outlines.Font) !Letters {
        var shelf: outlines.Shelf = .{ .shapes = &.{}, .bands = &.{}, .curves = &.{} };
        defer inline for (.{ shelf.shapes, shelf.bands, shelf.curves }) |list| gpa.free(list);

        var letter_count: usize = 0;
        for (fonts) |font| letter_count += font.letter_count;
        shelf.shapes = try gpa.alloc(shaders.Outline, letter_count);
        shelf.bands = try gpa.alloc(shaders.Band, letter_count * bands_in_letter);
        shelf.curves = try gpa.alloc(shaders.Curve, letter_count * curves_in_letter);

        var room: [outlines.max_curves]outlines.Curve = undefined;
        for (fonts) |*font| for (0..font.letter_count) |letter| {
            var pen: outlines.Pen = .{ .room = &room };
            font.draw(@intCast(letter), &pen);
            shelf.add(pen.curves(), outlines.steps);
            if (pen.is_full or shelf.is_full) return error.FontTooLarge;
        };
        return .{
            .shapes = try .with(gpu, shelf.shapes[0..shelf.shape_count]),
            .bands = try .with(gpu, shelf.bands[0..shelf.band_count]),
            .curves = try .with(gpu, shelf.curves[0..shelf.curve_count]),
        };
    }

    /// On average, with room to spare. Only while they are being made.
    const bands_in_letter = 24;
    const curves_in_letter = 512;

    fn free(self: Letters, gpu: *const vk.Gpu) void {
        inline for (.{ self.shapes, self.bands, self.curves }) |buffer| buffer.free(gpu);
    }

    fn places(self: Letters) shaders.Outlines {
        return .{ .shapes = self.shapes.address, .bands = self.bands.address, .curves = self.curves.address };
    }
};
