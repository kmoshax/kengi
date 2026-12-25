//! Flat things over the finished picture. The letters of all fonts lie on the GPU from the beginning, and the pictures of the game come
//! one after the other.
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
pub const Shown = struct {
    color: drawing.Picture,
    relief: ?drawing.Picture,

    /// Works out every smaller copy, which takes a while. It needs no GPU, so any thread can do it.
    pub fn init(gpa: std.mem.Allocator, color: images.Picture, relief: ?images.Picture) !Shown {
        return .{
            .color = try withSmaller(gpa, color, .colors),
            .relief = if (relief) |known| try withSmaller(gpa, known, .numbers) else null,
        };
    }

    pub fn free(self: Shown, gpa: std.mem.Allocator) void {
        gpa.free(pixelsOf(self.color));
        if (self.relief) |relief| gpa.free(pixelsOf(relief));
    }
};

pub const Flats = struct {
    pipelines: Pipelines = .{},
    letters: Letters,
    /// Where the shaders find each picture of the game, and nothing for those that are not there yet.
    picture_numbers: [bridge.max_pictures]u32 = @splat(0),
    relief_numbers: [bridge.max_pictures]u32 = @splat(0),

    pub fn init(gpa: std.mem.Allocator, gpu: *vk.Gpu, fonts: []const outlines.Font) !Flats {
        return .{ .letters = try .init(gpa, gpu, fonts) };
    }

    /// From the next picture on the game can show this one.
    pub fn hang(self: *Flats, gpa: std.mem.Allocator, gpu: *vk.Gpu, bindings: *drawing.Bindings, number: usize, shown: Shown) !void {
        if (shown.relief) |relief| self.relief_numbers[number] = try bindings.add(gpa, try relief.upload(gpu));
        self.picture_numbers[number] = try bindings.add(gpa, try shown.color.upload(gpu));
    }

    pub fn free(self: *const Flats, gpu: *vk.Gpu) void {
        self.pipelines.free(gpu);
        self.letters.free(gpu);
    }

    pub fn areMade(self: *const Flats) bool {
        return self.pipelines.all != null;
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
            const is_there = flat.number != 0;
            if (!is_there) flat.low_color, flat.high_color = .{ 0, 0 };
        }
        frame.flat_lamps = try copied(shaders.FlatLamp, room, overlay.lamps[0..overlay.lamp_count]);
        frame.flat_lamp_count = overlay.lamp_count;
        frame.drawn_shapes = .{
            .shapes = try copied(shaders.Outline, room, overlay.shapes[0..@min(overlay.shape_count, overlay.shapes.len)]),
            .bands = try copied(shaders.Band, room, overlay.bands[0..@min(overlay.band_count, overlay.bands.len)]),
            .curves = try copied(shaders.Curve, room, overlay.curves[0..@min(overlay.curve_count, overlay.curves.len)]),
        };
    }

    /// Over what is in the picture, or over nothing.
    pub fn draw(self: *const Flats, commands: c.VkCommandBuffer, screen: vk.Image, count: u32, over: pass.Over) void {
        if (count == 0 and over == .picture) return;
        pass.beginFlats(commands, screen, over);
        if (count > 0) {
            vk.use(commands, self.pipelines.get(.all));
            vk.device.CmdDraw(commands, 6, count, 0, 0);
        }
        pass.end(commands, &.{screen});
    }
};

fn copied(comptime Item: type, room: *drawing.Room, items: []const Item) !shaders.At(Item) {
    const places = room.take(Item, items.len) orelse return error.NoRoom;
    @memcpy(places.items, items);
    return places.address;
}

fn pixelsOf(picture: drawing.Picture) []const [4]f16 {
    return @alignCast(std.mem.bytesAsSlice([4]f16, picture.bytes));
}

fn withSmaller(gpa: std.mem.Allocator, picture: images.Picture, holds: images.Texture.Holds) !drawing.Picture {
    const levels = std.math.log2_int(u32, @max(picture.width, picture.height)) + 1;
    return .{
        .width = picture.width,
        .height = picture.height,
        .levels = levels,
        .format = .four_numbers,
        .bytes = std.mem.sliceAsBytes(try images.exact.levelsOf(gpa, picture, levels, holds)),
    };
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
