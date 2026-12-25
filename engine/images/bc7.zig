//! Packs colours with a fourth number, such as how solid they are. Of the eight ways that BC7 knows this uses three, and takes for
//! each square of 4 by 4 pixels the one that comes nearest:
//! - number 6 has one line through all four numbers, and 16 steps along it. It is best when they change together
//! - number 5 has a line through the colours and another one through the fourth number, with 4 steps on each
//! - number 4 has 8 steps on one of the two lines, whichever needs them more, but its ends are less exact
const std = @import("std");
const hot = @import("hot");
const Picture = @import("picture.zig").Picture;
const squares = @import("squares.zig");

const Color = @Vector(4, f32);
const Square = [16]Color;
/// How far along a line each pixel is.
const Steps = [16]u4;

pub const pack = hot.function("bc7.pack", packNow);

fn packNow(picture: Picture, out: []u8) void {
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
    var least = together.line.miss(square);
    const fourth_changes = highest - lowest > 2;
    if (fourth_changes) inline for (.{ evenly, colors_finer, fourth_finer }) |way| {
        const apart: Apart(way) = .init(square, colors, lowest, highest);
        const miss = apart.miss(square);
        if (miss < least) {
            least = miss;
            best = apart.bits();
        }
    };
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

        fn along(self: Self, step: u4) Color {
            return self.from + (self.to - self.from) * splat(part(step));
        }

        fn miss(self: Self, square: Square) f32 {
            var sum: f32 = 0;
            for (square, self.steps) |color, step| {
                const off = color - self.along(step);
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
        out.putSteps(15, self.line.steps);
        return out.all;
    }
};

/// How the bits of a square are shared out when its colours and its fourth number have a line each.
const Way = struct {
    number: u3,
    /// For each number of an end.
    color_bits: u4,
    fourth_bits: u4,
    last_color_step: u4,
    last_fourth_step: u4,
};
const evenly: Way = .{ .number = 5, .color_bits = 7, .fourth_bits = 8, .last_color_step = 3, .last_fourth_step = 3 };
const colors_finer: Way = .{ .number = 4, .color_bits = 5, .fourth_bits = 6, .last_color_step = 7, .last_fourth_step = 3 };
const fourth_finer: Way = .{ .number = 4, .color_bits = 5, .fourth_bits = 6, .last_color_step = 3, .last_fourth_step = 7 };

fn Apart(comptime way: Way) type {
    return struct {
        colors: Line(way.last_color_step),
        fourth: Line(way.last_fourth_step),

        const Self = @This();

        fn init(square: Square, colors: Square, lowest: f32, highest: f32) Self {
            const first = lineThrough(colors);
            const from, const to = Line(way.last_color_step).at(first.from, first.to, colors).betterEnds(colors);

            var fourths: Square = undefined;
            for (square, &fourths) |all, *fourth| fourth.* = all * Color{ 0, 0, 0, 1 };
            const low, const high = Line(way.last_fourth_step).at(.{ 0, 0, 0, lowest }, .{ 0, 0, 0, highest }, fourths).betterEnds(fourths);
            return .{
                .colors = Line(way.last_color_step).at(kept(from, way.color_bits), kept(to, way.color_bits), colors).turned(),
                .fourth = Line(way.last_fourth_step).at(kept(low, way.fourth_bits), kept(high, way.fourth_bits), fourths).turned(),
            };
        }

        fn miss(self: Self, square: Square) f32 {
            var sum: f32 = 0;
            for (square, self.colors.steps, self.fourth.steps) |all, color_step, fourth_step| {
                const off = all - self.colors.along(color_step) - self.fourth.along(fourth_step);
                sum += dot(off, off);
            }
            return sum;
        }

        fn bits(self: Self) u128 {
            var out: Bits = .{};
            out.put(@Int(.unsigned, way.number + 1), 1 << way.number);
            const nothing_swapped = 0;
            out.put(u2, nothing_swapped);
            if (way.number == 4) out.put(u1, @intFromBool(way.last_color_step > way.last_fourth_step));

            inline for (0..3) |channel| for ([_]Color{ self.colors.from, self.colors.to }) |end| out.putFirst(way.color_bits, end[channel]);
            for ([_]Color{ self.fourth.from, self.fourth.to }) |end| out.putFirst(way.fourth_bits, end[3]);

            // The line with fewer steps comes first.
            if (way.last_color_step <= way.last_fourth_step) out.putSteps(way.last_color_step, self.colors.steps);
            out.putSteps(way.last_fourth_step, self.fourth.steps);
            if (way.last_color_step > way.last_fourth_step) out.putSteps(way.last_color_step, self.colors.steps);
            return out.all;
        }
    };
}

/// What is left of a color with so many bits for each number. The highest ones are used again to fill up the rest.
fn kept(color: Color, comptime bit_count: u4) Color {
    const most: f32 = (1 << bit_count) - 1;
    const stored: @Vector(4, u8) = @intFromFloat(@round(color * splat(most / 255)));
    if (bit_count == 8) return @floatFromInt(stored);
    return @floatFromInt(stored << @splat(8 - bit_count) | stored >> @splat(2 * bit_count - 8));
}

const Bits = struct {
    all: u128 = 0,
    used: u8 = 0,

    fn put(self: *Bits, comptime T: type, value: T) void {
        self.all |= @as(u128, value) << @intCast(self.used);
        self.used += @bitSizeOf(T);
    }

    /// The highest bits of a whole number below 256.
    fn putFirst(self: *Bits, comptime bit_count: u4, number: f32) void {
        self.put(@Int(.unsigned, bit_count), @intCast(@as(u8, @intFromFloat(number)) >> (8 - bit_count)));
    }

    /// The first step has one bit less than the others.
    fn putSteps(self: *Bits, comptime last_step: u4, steps: Steps) void {
        const Step = std.math.IntFittingRange(0, last_step);
        self.put(@Int(.unsigned, @bitSizeOf(Step) - 1), @intCast(steps[0]));
        for (steps[1..]) |step| self.put(Step, @intCast(step));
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
