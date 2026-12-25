//! Sorts the curves of a shape so that a pixel has to look at only a few of them (Lengyel 2017, "GPU-Centered Font Rendering Directly from
//! Glyph Outlines"). The shape is cut into rows and into columns, and each has a list of the curves that touch it. The curves themselves lie
//! in that list, once for each band, so that a pixel reads them one after the other.
const std = @import("std");
const gpu = @import("shaders");
const hot = @import("hot");
const Font = @import("font.zig").Font;
const path = @import("path.zig");
const Curve = path.Curve;

/// Places on the card are whole numbers, so many for one unit. Points between two others are then still exact.
pub const steps = 4;

/// The most curves in one shape.
pub const max_curves = 1024;
const max_bands = 12;
/// More bands than this gives would hardly make the lists shorter.
const curves_in_band = 3;

/// Where shapes are written to. Nothing is written when there is no room, and `is_full` says so.
pub const Shelf = struct {
    shapes: []gpu.Outline,
    bands: []gpu.Band,
    curves: []gpu.Curve,
    shape_count: usize = 0,
    band_count: usize = 0,
    curve_count: usize = 0,
    is_full: bool = false,

    /// `scale` is how many units of the card one unit of the curves is.
    pub fn add(self: *Shelf, curves: []Curve, scale: f32) void {
        const before = self.*;
        self.write(curves, scale) catch {
            self.* = before;
            self.is_full = true;
        };
    }

    /// Every letter of a font.
    pub const addLetters = hot.function("Shelf.addLetters", addLettersNow);

    fn addLettersNow(self: *Shelf, font: *const Font) void {
        var room: [max_curves]Curve = undefined;
        for (0..font.letter_count) |letter| {
            var pen: path.Pen = .{ .room = &room };
            font.draw(@intCast(letter), &pen);
            self.add(pen.curves(), steps);
            if (pen.is_full) self.is_full = true;
            if (self.is_full) return;
        }
    }

    fn write(self: *Shelf, curves: []Curve, scale: f32) !void {
        if (self.shape_count == self.shapes.len) return error.Full;
        const place = &self.shapes[self.shape_count];
        self.shape_count += 1;
        place.* = .{ .low = .{ 0, 0 }, .high = .{ 0, 0 }, .rows = 0, .columns = 0, .first = @intCast(self.band_count) };
        if (curves.len == 0) return;

        for (curves) |*curve| curve.* = .{ .begin = rounded(curve.begin, scale), .via = rounded(curve.via, scale), .end = rounded(curve.end, scale) };
        place.low = curves[0].begin;
        place.high = curves[0].begin;
        for (curves) |curve| for (0..2) |axis| {
            place.low[axis] = @min(place.low[axis], curve.low(@intCast(axis)));
            place.high[axis] = @max(place.high[axis], curve.high(@intCast(axis)));
        };

        const count: u32 = @intCast(std.math.clamp(curves.len / curves_in_band, 1, max_bands));
        place.rows = count;
        place.columns = count;
        // A row is a part of the height, and its pixels look to the right.
        try self.writeBands(curves, count, 1, place.*);
        try self.writeBands(curves, count, 0, place.*);
    }

    /// `across` is the axis that is cut.
    fn writeBands(self: *Shelf, curves: []Curve, count: u32, across: u1, shape: gpu.Outline) !void {
        const along = 1 - across;
        // A pixel can stop at the first curve that ends before it.
        std.mem.sort(Curve, curves, along, endsLater);

        const size = (shape.high[across] - shape.low[across]) / @as(f32, @floatFromInt(count));
        for (0..count) |number| {
            if (self.band_count == self.bands.len) return error.Full;
            const first = self.curve_count;
            const low = shape.low[across] + size * @as(f32, @floatFromInt(number)) - 1;
            const high = low + size + 2;

            for (curves) |curve| {
                const is_level = curve.low(across) == curve.high(across);
                if (is_level or curve.high(across) < low or curve.low(across) > high) continue;
                if (self.curve_count == self.curves.len) return error.Full;
                self.curves[self.curve_count] = .{ .begin = pack(curve.begin), .via = pack(curve.via), .end = pack(curve.end) };
                self.curve_count += 1;
            }
            self.bands[self.band_count] = .{ .first = @intCast(first), .count = @intCast(self.curve_count - first) };
            self.band_count += 1;
        }
    }
};

fn endsLater(axis: u1, a: Curve, b: Curve) bool {
    return a.high(axis) > b.high(axis);
}

fn rounded(point: path.Point, scale: f32) path.Point {
    var out: path.Point = undefined;
    for (&out, point) |*to, from| to.* = std.math.clamp(@round(from * scale), -32768, 32767);
    return out;
}

/// Two whole numbers of 16 bits.
fn pack(point: path.Point) u32 {
    const x: i16 = @intFromFloat(point[0]);
    const y: i16 = @intFromFloat(point[1]);
    return @as(u32, @as(u16, @bitCast(x))) | @as(u32, @as(u16, @bitCast(y))) << 16;
}
