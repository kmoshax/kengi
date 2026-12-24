//! Packs squares of 4 by 4 pixels into 16 bytes, which GPUs read as they are. Of the eight ways that BC7 knows this uses
//! number 6: one line through all four channels, and how far along it each pixel is.
const std = @import("std");
const Picture = @import("picture.zig").Picture;

pub const side = 4;
pub const square_bytes = 16;

const Color = @Vector(4, f32);
const Square = [16]Color;

pub fn packedSize(width: u32, height: u32) usize {
    return squares(width) * squares(height) * square_bytes;
}

fn squares(length: u32) usize {
    return (length + side - 1) / side;
}

pub fn pack(picture: Picture, out: []u8) void {
    const across = squares(picture.width);

    for (0..squares(picture.height)) |row| for (0..across) |column| {
        const square = squareAt(picture, @intCast(column * side), @intCast(row * side));
        const bits = packSquare(square);
        std.mem.writeInt(u128, out[(row * across + column) * square_bytes ..][0..square_bytes], bits, .little);
    };
}

fn squareAt(picture: Picture, x: u32, y: u32) Square {
    var square: Square = undefined;
    for (&square, 0..) |*color, i| {
        const pixel = picture.at(x + @as(u32, @intCast(i % side)), y + @as(u32, @intCast(i / side)));
        color.* = @floatFromInt(@as(@Vector(4, u8), pixel));
    }
    return square;
}

fn packSquare(square: Square) u128 {
    const line = lineThrough(square);
    var from: End = .nearest(line.from);
    var to: End = .nearest(line.to);
    var steps = stepsAlong(square, from.color(), to.color());

    // The first step has only 3 bits, so its line may have to run the other way.
    if (steps[0] > 7) {
        std.mem.swap(End, &from, &to);
        for (&steps) |*step| step.* = 15 - step.*;
    }

    var bits: Bits = .{};
    bits.put(u7, 1 << 6);
    for (0..4) |channel| {
        bits.put(u7, from.channels[channel]);
        bits.put(u7, to.channels[channel]);
    }
    bits.put(u1, from.lowest);
    bits.put(u1, to.lowest);
    bits.put(u3, @intCast(steps[0]));
    for (steps[1..]) |step| bits.put(u4, step);
    return bits.all;
}

const Bits = struct {
    all: u128 = 0,
    used: u8 = 0,

    fn put(self: *Bits, comptime T: type, value: T) void {
        self.all |= @as(u128, value) << @intCast(self.used);
        self.used += @bitSizeOf(T);
    }
};

/// One end of the line: 7 bits for each channel, and a lowest bit that all four share.
const End = struct {
    channels: [4]u7,
    lowest: u1,

    fn nearest(wanted: Color) End {
        const even = withLowest(wanted, 0);
        const odd = withLowest(wanted, 1);
        return if (even.miss(wanted) <= odd.miss(wanted)) even else odd;
    }

    fn withLowest(wanted: Color, lowest: u1) End {
        const halves = @round((wanted - @as(Color, @splat(lowest))) / @as(Color, @splat(2)));
        const inside = @min(@max(halves, @as(Color, @splat(0))), @as(Color, @splat(127)));
        return .{ .channels = @as(@Vector(4, u7), @intFromFloat(inside)), .lowest = lowest };
    }

    fn color(self: End) Color {
        const halves: Color = @floatFromInt(@as(@Vector(4, u7), self.channels));
        return halves * @as(Color, @splat(2)) + @as(Color, @splat(self.lowest));
    }

    fn miss(self: End, wanted: Color) f32 {
        return @reduce(.Add, @abs(self.color() - wanted));
    }
};

fn lineThrough(square: Square) struct { from: Color, to: Color } {
    var middle: Color = @splat(0);
    for (square) |color| middle += color / @as(Color, @splat(16));

    var axis: Color = @splat(0);
    for (square) |color| {
        if (dot(color - middle, color - middle) > dot(axis, axis)) axis = color - middle;
    }

    // Each round turns the axis further to where the colors differ most.
    for (0..3) |_| {
        var next: Color = @splat(0);
        for (square) |color| next += (color - middle) * @as(Color, @splat(dot(color - middle, axis)));
        const length = @sqrt(dot(next, next));
        if (length == 0) break;
        axis = next / @as(Color, @splat(length));
    }

    var low: f32 = 0;
    var high: f32 = 0;
    for (square) |color| {
        const along = dot(color - middle, axis);
        low = @min(low, along);
        high = @max(high, along);
    }
    return .{
        .from = inRange(middle + axis * @as(Color, @splat(low))),
        .to = inRange(middle + axis * @as(Color, @splat(high))),
    };
}

fn stepsAlong(square: Square, from: Color, to: Color) [16]u4 {
    const line = to - from;
    const length = @max(1, dot(line, line));

    var steps: [16]u4 = undefined;
    for (square, &steps) |color, *step| {
        const along = @round(dot(color - from, line) / length * 15);
        step.* = @intFromFloat(std.math.clamp(along, 0, 15));
    }
    return steps;
}

fn inRange(color: Color) Color {
    return @min(@max(color, @as(Color, @splat(0))), @as(Color, @splat(255)));
}

fn dot(a: Color, b: Color) f32 {
    return @reduce(.Add, a * b);
}
