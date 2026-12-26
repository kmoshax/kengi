//! Packs colours with a fourth number, such as how solid they are. Of the eight ways that BC7 knows this uses three, and takes for
//! each square of 4 by 4 pixels the one that comes nearest:
//! - number 6 has one line through all four numbers, and 16 steps along it. It is best when they change together
//! - number 5 has a line through the colours and another one through the fourth number, with 4 steps on each
//! - number 4 has 8 steps on one of the two lines, whichever needs them more, but its ends are less exact
//! All 16 pixels are worked on at once.
const std = @import("std");
const hot = @import("hot");
const Picture = @import("picture.zig").Picture;
const squares = @import("squares.zig");

/// One number of every pixel in a square.
const Row = @Vector(16, f32);
const Color = @Vector(4, f32);

pub const pack = hot.function("bc7.pack", packNow);

fn packNow(picture: Picture, out: []u8) void {
    squares.packAll(picture, out, packSquare);
}

fn packSquare(pixels: squares.Square) [squares.bytes]u8 {
    const numbers = rowsOf(pixels);
    const together: Together = .init(numbers);
    var least = together.line.miss(numbers);
    var best = together.bits();

    const fourth_changes = @reduce(.Max, numbers[3]) - @reduce(.Min, numbers[3]) > 2;
    if (fourth_changes) {
        const colors = Through(3).init(numbers[0..3].*);
        const fourth = Through(1).init(numbers[3..4].*);
        inline for (.{ evenly, colors_finer, fourth_finer }) |way| {
            const apart: Apart(way) = .init(numbers, colors, fourth);
            const miss = apart.miss(numbers);
            if (miss < least) {
                least = miss;
                best = apart.bits();
            }
        }
    }
    return @bitCast(std.mem.nativeToLittle(u128, best));
}

fn rowsOf(pixels: squares.Square) [4]Row {
    const bytes: @Vector(64, u8) = @bitCast(pixels);
    var rows: [4]Row = undefined;
    for (&rows, std.simd.deinterlace(4, bytes)) |*row, of_one| row.* = @floatFromInt(of_one);
    return rows;
}

/// A line between two ends, along the way in which so many numbers differ most.
fn Through(comptime count: usize) type {
    return struct {
        from: End,
        to: End,

        const End = @Vector(count, f32);

        fn init(numbers: [count]Row) @This() {
            @setFloatMode(.optimized);
            var middle: End = undefined;
            var off: [count]Row = undefined;
            var distance: Row = @splat(0);
            inline for (0..count) |i| {
                middle[i] = @reduce(.Add, numbers[i]) / 16;
                off[i] = numbers[i] - all(middle[i]);
                distance += off[i] * off[i];
            }

            const farthest = std.simd.firstIndexOfValue(distance, @reduce(.Max, distance)).?;
            var axis: End = undefined;
            inline for (0..count) |i| axis[i] = @as([16]f32, off[i])[farthest];
            axis = turnedToMost(off, axis);

            var along: Row = @splat(0);
            inline for (0..count) |i| along += off[i] * all(axis[i]);
            const low = @min(0, @reduce(.Min, along));
            const high = @max(0, @reduce(.Max, along));
            return .{ .from = inRange(middle + axis * splat(low)), .to = inRange(middle + axis * splat(high)) };
        }

        /// Each round turns the axis further to where the numbers differ most.
        fn turnedToMost(off: [count]Row, first: End) End {
            @setFloatMode(.optimized);
            var changes_with: [count]End = undefined;
            inline for (0..count) |i| inline for (i..count) |k| {
                const both = @reduce(.Add, off[i] * off[k]);
                changes_with[i][k] = both;
                changes_with[k][i] = both;
            };

            var axis = first;
            for (0..3) |_| {
                var next: End = @splat(0);
                inline for (0..count) |i| next += changes_with[i] * splat(axis[i]);
                const length = @sqrt(@reduce(.Add, next * next));
                if (length == 0) break;
                axis = next / splat(length);
            }
            return axis;
        }

        fn splat(number: f32) End {
            return @splat(number);
        }
    };
}

/// Two ends, and how many steps from the first one each pixel is.
fn Line(comptime count: usize, comptime last_step: comptime_int) type {
    return struct {
        from: End,
        to: End,
        steps: Row,

        const Self = @This();
        const End = @Vector(count, f32);

        fn at(from: End, to: End, numbers: [count]Row) Self {
            @setFloatMode(.optimized);
            const way = to - from;
            const length = @max(1, @reduce(.Add, way * way));
            const scaled = way * @as(End, @splat(last_step / length));

            var along: Row = @splat(0.5);
            inline for (0..count) |i| along += (numbers[i] - all(from[i])) * all(scaled[i]);
            return .{ .from = from, .to = to, .steps = @floor(@min(@max(along, all(0)), all(last_step))) };
        }

        /// The ends that fit best when the steps stay what they are (least squares).
        fn betterEnds(self: Self, numbers: [count]Row) struct { End, End } {
            @setFloatMode(.optimized);
            const to_share = self.steps * all(1.0 / @as(f32, last_step));
            const from_share = all(1) - to_share;
            const from_from = @reduce(.Add, from_share * from_share);
            const from_to = @reduce(.Add, from_share * to_share);
            const to_to = @reduce(.Add, to_share * to_share);
            const both = from_from * to_to - from_to * from_to;
            if (both < 1e-3) return .{ self.from, self.to };

            var from: End = undefined;
            var to: End = undefined;
            inline for (0..count) |i| {
                const from_sum = @reduce(.Add, numbers[i] * from_share);
                const to_sum = @reduce(.Add, numbers[i] * to_share);
                from[i] = (from_sum * to_to - to_sum * from_to) / both;
                to[i] = (to_sum * from_from - from_sum * from_to) / both;
            }
            return .{ inRange(from), inRange(to) };
        }

        fn miss(self: Self, numbers: [count]Row) f32 {
            @setFloatMode(.optimized);
            const share = self.steps * all(1.0 / @as(f32, last_step));
            var sum: Row = @splat(0);
            inline for (0..count) |i| {
                const off = numbers[i] - all(self.from[i]) - all(self.to[i] - self.from[i]) * share;
                sum += off * off;
            }
            return @reduce(.Add, sum);
        }

        /// The first step has one bit less than the others, so the line may have to run the other way.
        fn turned(self: Self) Self {
            if (self.steps[0] <= last_step / 2) return self;
            return .{ .from = self.to, .to = self.from, .steps = all(last_step) - self.steps };
        }
    };
}

const Together = struct {
    line: Line(4, 15),

    fn init(numbers: [4]Row) Together {
        const first: Through(4) = .init(numbers);
        const from, const to = Line(4, 15).at(first.from, first.to, numbers).betterEnds(numbers);
        return .{ .line = Line(4, 15).at(StoredEnd.nearest(from).color(), StoredEnd.nearest(to).color(), numbers).turned() };
    }

    fn bits(self: Together) u128 {
        const from: StoredEnd = .nearest(self.line.from);
        const to: StoredEnd = .nearest(self.line.to);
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
        colors: Line(3, way.last_color_step),
        fourth: Line(1, way.last_fourth_step),

        const Self = @This();

        fn init(numbers: [4]Row, colors: Through(3), fourth: Through(1)) Self {
            return .{
                .colors = along(3, way.last_color_step, way.color_bits, colors, numbers[0..3].*),
                .fourth = along(1, way.last_fourth_step, way.fourth_bits, fourth, numbers[3..4].*),
            };
        }

        fn along(comptime count: usize, comptime last_step: u4, comptime bit_count: u4, first: Through(count), numbers: [count]Row) Line(count, last_step) {
            const from, const to = Line(count, last_step).at(first.from, first.to, numbers).betterEnds(numbers);
            return Line(count, last_step).at(kept(from, bit_count), kept(to, bit_count), numbers).turned();
        }

        fn miss(self: Self, numbers: [4]Row) f32 {
            return self.colors.miss(numbers[0..3].*) + self.fourth.miss(numbers[3..4].*);
        }

        fn bits(self: Self) u128 {
            var out: Bits = .{};
            out.put(@Int(.unsigned, way.number + 1), 1 << way.number);
            const nothing_swapped = 0;
            out.put(u2, nothing_swapped);
            if (way.number == 4) out.put(u1, @intFromBool(way.last_color_step > way.last_fourth_step));

            inline for (0..3) |channel| for ([_]@Vector(3, f32){ self.colors.from, self.colors.to }) |end| out.putFirst(way.color_bits, end[channel]);
            for ([_]f32{ self.fourth.from[0], self.fourth.to[0] }) |end| out.putFirst(way.fourth_bits, end);

            // The line with fewer steps comes first.
            if (way.last_color_step <= way.last_fourth_step) out.putSteps(way.last_color_step, self.colors.steps);
            out.putSteps(way.last_fourth_step, self.fourth.steps);
            if (way.last_color_step > way.last_fourth_step) out.putSteps(way.last_color_step, self.colors.steps);
            return out.all;
        }
    };
}

/// What is left of numbers with so many bits for each. The highest ones are used again to fill up the rest.
fn kept(numbers: anytype, comptime bit_count: u4) @TypeOf(numbers) {
    const Numbers = @TypeOf(numbers);
    const Whole = @Vector(@typeInfo(Numbers).vector.len, u8);
    const most: f32 = (1 << bit_count) - 1;
    const stored: Whole = @intFromFloat(@round(numbers * @as(Numbers, @splat(most / 255))));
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
    fn putSteps(self: *Bits, comptime last_step: comptime_int, steps: Row) void {
        const bit_count = @bitSizeOf(std.math.IntFittingRange(0, last_step));
        const places = std.simd.iota(u6, 16) * @as(@Vector(16, u6), @splat(bit_count));
        const whole: @Vector(16, u32) = @intFromFloat(steps);
        const together = @reduce(.Or, @as(@Vector(16, u64), whole) << places);
        self.put(@Int(.unsigned, bit_count - 1), @intCast(together & last_step));
        self.put(@Int(.unsigned, 15 * bit_count), @truncate(together >> bit_count));
    }
};

/// One end of the line of number 6: 7 bits for each channel, and a lowest bit that all four share.
const StoredEnd = struct {
    channels: [4]u7,
    lowest: u1,

    fn nearest(wanted: Color) StoredEnd {
        const even = withLowest(wanted, 0);
        const odd = withLowest(wanted, 1);
        return if (even.miss(wanted) <= odd.miss(wanted)) even else odd;
    }

    fn withLowest(wanted: Color, lowest: u1) StoredEnd {
        const halves = @round((wanted - @as(Color, @splat(lowest))) / @as(Color, @splat(2)));
        const inside = @min(@max(halves, @as(Color, @splat(0))), @as(Color, @splat(127)));
        return .{ .channels = @as(@Vector(4, u7), @intFromFloat(inside)), .lowest = lowest };
    }

    fn color(self: StoredEnd) Color {
        const halves: Color = @floatFromInt(@as(@Vector(4, u7), self.channels));
        return halves * @as(Color, @splat(2)) + @as(Color, @splat(self.lowest));
    }

    fn miss(self: StoredEnd, wanted: Color) f32 {
        const off = self.color() - wanted;
        return @reduce(.Add, off * off);
    }
};

fn inRange(numbers: anytype) @TypeOf(numbers) {
    return @min(@max(numbers, @as(@TypeOf(numbers), @splat(0))), @as(@TypeOf(numbers), @splat(255)));
}

fn all(number: f32) Row {
    return @splat(number);
}
