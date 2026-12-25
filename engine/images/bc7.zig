//! Packs colours with a fourth number, such as how solid they are. Of the eight ways that BC7 knows this uses two, and takes for
//! each square of 4 by 4 pixels the one that comes nearer:
//! - number 6 has one line through all four numbers, and 16 steps along it. It is best when they change together
//! - number 5 has a line through the colours and another one through the fourth number, with 4 steps on each
const std = @import("std");
const Picture = @import("picture.zig").Picture;
const squares = @import("squares.zig");

const Color = @Vector(4, f32);
const Square = [16]Color;
/// How far along a line each pixel is.
const Steps = [16]u4;

pub fn pack(picture: Picture, out: []u8) void {
    squares.packAll(picture, out, packSquare);
}

fn packSquare(pixels: squares.Square) [squares.bytes]u8 {
    var square: Square = undefined;
    var colors: Square = undefined;
    var lowest: f32 = 255;
    var highest: f32 = 0;
    for (pixels, &square, &colors) |pixel, *all, *color| {
        all.* = @floatFromInt(@as(@Vector(4, u8), pixel));
        color.* = all.* * Color{ 1, 1, 1, 0 };
        lowest = @min(lowest, all.*[3]);
        highest = @max(highest, all.*[3]);
    }

    const together: Together = .init(square);
    var best = together.bits();
    const fourth_changes = highest - lowest > 2;
    if (fourth_changes) {
        const apart: Apart = .init(square, colors, lowest, highest);
        if (apart.line.miss(square) < together.line.miss(square)) best = apart.bits();
    }
    return @bitCast(std.mem.nativeToLittle(u128, best));
}

/// Two ends, and what each pixel takes from them.
fn Line(comptime last_step: u4) type {
    return struct {
        from: Color,
        to: Color,
        steps: Steps,

        const Self = @This();

        fn at(from: Color, to: Color, square: Square) Self {
            const way = to - from;
            const length = @max(1, dot(way, way));
            const scaled = way * splat(@as(f32, last_step) / length);

            var self: Self = .{ .from = from, .to = to, .steps = undefined };
            for (square, &self.steps) |color, *step| {
                step.* = @intFromFloat(std.math.clamp(dot(color - from, scaled) + 0.5, 0, @as(f32, last_step)));
            }
            return self;
        }

        /// The ends that fit best when the steps stay what they are (least squares).
        fn betterEnds(self: Self, square: Square) struct { Color, Color } {
            var from_from: f32 = 0;
            var from_to: f32 = 0;
            var to_to: f32 = 0;
            var from_sum: Color = splat(0);
            var to_sum: Color = splat(0);
            for (square, self.steps) |color, step| {
                const share = part(step);
                from_from += (1 - share) * (1 - share);
                from_to += (1 - share) * share;
                to_to += share * share;
                from_sum += color * splat(1 - share);
                to_sum += color * splat(share);
            }
            const both = from_from * to_to - from_to * from_to;
            if (both < 1e-3) return .{ self.from, self.to };
            return .{
                inRange((from_sum * splat(to_to) - to_sum * splat(from_to)) / splat(both)),
                inRange((to_sum * splat(from_from) - from_sum * splat(from_to)) / splat(both)),
            };
        }

        fn miss(self: Self, square: Square) f32 {
            var sum: f32 = 0;
            for (square, self.steps) |color, step| {
                const off = color - self.from - (self.to - self.from) * splat(part(step));
                sum += dot(off, off);
            }
            return sum;
        }

        /// The first step has one bit less than the others, so the line may have to run the other way.
        fn turned(self: Self) Self {
            if (self.steps[0] <= last_step / 2) return self;
            var other: Self = .{ .from = self.to, .to = self.from, .steps = undefined };
            for (self.steps, &other.steps) |step, *new| new.* = last_step - step;
            return other;
        }

        fn part(step: u4) f32 {
            return @as(f32, @floatFromInt(step)) / @as(f32, last_step);
        }
    };
}

const Together = struct {
    line: Line(15),

    fn init(square: Square) Together {
        const first = lineThrough(square);
        const from, const to = Line(15).at(first.from, first.to, square).betterEnds(square);
        return .{ .line = Line(15).at(End.nearest(from).color(), End.nearest(to).color(), square).turned() };
    }

    fn bits(self: Together) u128 {
        const from: End = .nearest(self.line.from);
        const to: End = .nearest(self.line.to);
        var out: Bits = .{};
        out.put(u7, 1 << 6);
        for (0..4) |channel| {
            out.put(u7, from.channels[channel]);
            out.put(u7, to.channels[channel]);
        }
        out.put(u1, from.lowest);
        out.put(u1, to.lowest);
        out.put(u3, @intCast(self.line.steps[0]));
        for (self.line.steps[1..]) |step| out.put(u4, step);
        return out.all;
    }
};

const Apart = struct {
    /// Through the colours. Its fourth number is not used while packing, only to see how good it is.
    line: Lines,

    const Lines = struct {
        colors: Line(3),
        fourth: Line(3),

        fn miss(self: Lines, square: Square) f32 {
            var sum: f32 = 0;
            for (square, self.colors.steps, self.fourth.steps) |all, color_step, fourth_step| {
                const color = self.colors.from + (self.colors.to - self.colors.from) * splat(@as(f32, @floatFromInt(color_step)) / 3);
                const fourth = self.fourth.from + (self.fourth.to - self.fourth.from) * splat(@as(f32, @floatFromInt(fourth_step)) / 3);
                const off = all - color - fourth;
                sum += dot(off, off);
            }
            return sum;
        }
    };

    fn init(square: Square, colors: Square, lowest: f32, highest: f32) Apart {
        const first = lineThrough(colors);
        const from, const to = Line(3).at(first.from, first.to, colors).betterEnds(colors);

        var fourths: Square = undefined;
        for (square, &fourths) |all, *fourth| fourth.* = all * Color{ 0, 0, 0, 1 };
        const low, const high = Line(3).at(.{ 0, 0, 0, lowest }, .{ 0, 0, 0, highest }, fourths).betterEnds(fourths);
        return .{ .line = .{
            .colors = Line(3).at(sevenBits(from), sevenBits(to), colors).turned(),
            .fourth = Line(3).at(@round(low), @round(high), fourths).turned(),
        } };
    }

    /// What is left of a color with 7 bits for each channel.
    fn sevenBits(color: Color) Color {
        const stored: @Vector(4, u8) = @intFromFloat(@round(color * splat(127.0 / 255.0)));
        return @floatFromInt(stored << @splat(1) | stored >> @splat(6));
    }

    fn bits(self: Apart) u128 {
        const colors = self.line.colors;
        const fourth = self.line.fourth;
        var out: Bits = .{};
        out.put(u6, 1 << 5);
        out.put(u2, 0);
        inline for (0..3) |channel| {
            out.put(u7, @intCast(@as(u8, @intFromFloat(colors.from[channel])) >> 1));
            out.put(u7, @intCast(@as(u8, @intFromFloat(colors.to[channel])) >> 1));
        }
        out.put(u8, @intFromFloat(fourth.from[3]));
        out.put(u8, @intFromFloat(fourth.to[3]));
        for ([_]Steps{ colors.steps, fourth.steps }) |steps| {
            out.put(u1, @intCast(steps[0]));
            for (steps[1..]) |step| out.put(u2, @intCast(step));
        }
        return out.all;
    }
};

const Bits = struct {
    all: u128 = 0,
    used: u8 = 0,

    fn put(self: *Bits, comptime T: type, value: T) void {
        self.all |= @as(u128, value) << @intCast(self.used);
        self.used += @bitSizeOf(T);
    }
};

/// One end of the line of number 6: 7 bits for each channel, and a lowest bit that all four share.
const End = struct {
    channels: [4]u7,
    lowest: u1,

    fn nearest(wanted: Color) End {
        const even = withLowest(wanted, 0);
        const odd = withLowest(wanted, 1);
        return if (even.miss(wanted) <= odd.miss(wanted)) even else odd;
    }

    fn withLowest(wanted: Color, lowest: u1) End {
        const halves = @round((wanted - splat(lowest)) / splat(2));
        const inside = @min(@max(halves, splat(0)), splat(127));
        return .{ .channels = @as(@Vector(4, u7), @intFromFloat(inside)), .lowest = lowest };
    }

    fn color(self: End) Color {
        const halves: Color = @floatFromInt(@as(@Vector(4, u7), self.channels));
        return halves * splat(2) + splat(self.lowest);
    }

    fn miss(self: End, wanted: Color) f32 {
        const off = self.color() - wanted;
        return dot(off, off);
    }
};

/// Along the way in which the colors differ most.
fn lineThrough(square: Square) struct { from: Color, to: Color } {
    var middle: Color = splat(0);
    for (square) |color| middle += color / splat(16);

    var axis: Color = splat(0);
    for (square) |color| {
        if (dot(color - middle, color - middle) > dot(axis, axis)) axis = color - middle;
    }

    // Each round turns the axis further to where the colors differ most.
    for (0..3) |_| {
        var next: Color = splat(0);
        for (square) |color| next += (color - middle) * splat(dot(color - middle, axis));
        const length = @sqrt(dot(next, next));
        if (length == 0) break;
        axis = next / splat(length);
    }

    var low: f32 = 0;
    var high: f32 = 0;
    for (square) |color| {
        const along = dot(color - middle, axis);
        low = @min(low, along);
        high = @max(high, along);
    }
    return .{ .from = inRange(middle + axis * splat(low)), .to = inRange(middle + axis * splat(high)) };
}

fn inRange(color: Color) Color {
    return @min(@max(color, splat(0)), splat(255));
}

fn splat(number: f32) Color {
    return @splat(number);
}

fn dot(a: Color, b: Color) f32 {
    return @reduce(.Add, a * b);
}
