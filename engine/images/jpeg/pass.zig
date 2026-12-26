const std = @import("std");
const Bits = @import("bits.zig").Bits;
const Codes = @import("codes.zig").Codes;
const Plane = @import("plane.zig").Plane;
const Square = @import("plane.zig").Square;
const side = @import("plane.zig").side;

/// The waves of a square are stored from the widest to the finest.
pub const order = [64]u8{
    0,  1,  8,  16, 9,  2,  3,  10, 17, 24, 32, 25, 18, 11, 4,  5,  12, 19, 26, 33, 40, 48, 41, 34, 27, 20, 13, 6,  7,  14, 21, 28,
    35, 42, 49, 56, 57, 50, 43, 36, 29, 22, 15, 23, 30, 37, 44, 51, 58, 59, 52, 45, 38, 31, 39, 46, 53, 60, 61, 54, 47, 55, 62, 63,
};

/// One way through the picture. A baseline file has one that says everything, or one for each plane. In a progressive file each
/// pass adds more waves, or one more bit to those that are known.
pub const Pass = struct {
    bits: Bits,
    restarts: u32,
    is_progressive: bool,

    parts: [3]Part = undefined,
    part_count: usize = 0,

    /// Which waves it brings, and from which bit on.
    from: u8 = 0,
    to: u8 = 63,
    is_better: bool = false,
    lowest_bit: u4 = 0,

    /// So many squares have nothing new.
    nothing_for: u32 = 0,

    /// One plane, and its tables: for the first wave, which is the average, and for all others.
    pub const Part = struct {
        plane: *Plane,
        first: ?*const Codes,
        other: ?*const Codes,
        /// Only there when nobody wants to know the other waves.
        steps: ?*const Codes.Steps = null,
        average: i32 = 0,
    };

    pub fn add(self: *Pass, part: Part) void {
        self.parts[self.part_count] = part;
        self.part_count += 1;
    }

    pub fn choose(self: *Pass, bytes: *const [3]u8) !void {
        if (!self.is_progressive) return;
        self.from = bytes[0];
        self.to = bytes[1];
        self.is_better = bytes[2] >> 4 != 0;
        self.lowest_bit = std.math.cast(u4, bytes[2] & 15) orelse return error.BrokenJpeg;

        const is_average = self.from == 0;
        if (self.to > 63 or self.from > self.to or self.lowest_bit > 13) return error.BrokenJpeg;
        if (is_average and self.to != 0) return error.BrokenJpeg;
        if (!is_average and self.part_count != 1) return error.BrokenJpeg;
    }

    pub fn read(self: *Pass, width: u32, height: u32) !void {
        const parts = self.parts[0..self.part_count];
        for (parts) |part| {
            const needs_first = self.from == 0 and !self.is_better;
            const needs_other = self.to > 0;
            if ((needs_first and part.first == null) or (needs_other and part.other == null)) return error.BrokenJpeg;
        }

        // Alone, a plane has only the squares that show something. Together they come in groups that cover the same place.
        const alone = parts.len == 1;
        const across, const down = if (alone) parts[0].plane.shownSquares(width, height) else parts[0].plane.groups();
        var until_restart = self.restarts;
        for (0..down) |row| for (0..across) |column| {
            if (self.restarts > 0) {
                if (until_restart == 0) {
                    try self.restart();
                    until_restart = self.restarts;
                }
                until_restart -= 1;
            }
            if (alone) try self.readSquare(&parts[0], column, row) else for (parts) |*part| try self.readGroup(part, column, row);
        };
    }

    fn restart(self: *Pass) !void {
        try self.bits.restart();
        self.nothing_for = 0;
        for (&self.parts) |*part| part.average = 0;
    }

    fn readGroup(self: *Pass, part: *Part, column: usize, row: usize) !void {
        const wide = part.plane.wide;
        const high = part.plane.high;
        for (0..high) |y| for (0..wide) |x| try self.readSquare(part, column * wide + x, row * high + y);
    }

    fn readSquare(self: *Pass, part: *Part, x: usize, y: usize) !void {
        if (self.from == 0) {
            const average = part.plane.average(x, y);
            try if (self.is_better) self.improveAverage(average) else self.readAverage(part, average);
            if (self.is_progressive) return;
            if (part.steps) |steps| return self.skipWaves(part, steps);
        }
        const square = part.plane.square(x, y);
        return if (self.is_better) self.improveWaves(part, square) else self.readWaves(part, square, @max(1, self.from));
    }

    /// Stored as its difference from the square before.
    fn readAverage(self: *Pass, part: *Part, average: *i16) !void {
        const size = try part.first.?.next(&self.bits);
        if (size > 15) return error.BrokenJpeg;
        part.average +%= try self.signed(@intCast(size));
        average.* = std.math.lossyCast(i16, @as(i64, part.average) << self.lowest_bit);
    }

    fn improveAverage(self: *Pass, average: *i16) !void {
        if (try self.bits.takeOne()) average.* |= self.step();
    }

    fn step(self: *const Pass) i16 {
        return @as(i16, 1) << self.lowest_bit;
    }

    fn readWaves(self: *Pass, part: *Part, square: *Square, from: u8) !void {
        if (self.nothing_for > 0) {
            self.nothing_for -= 1;
            return;
        }
        var wave: usize = from;
        while (wave <= self.to) {
            const code = try part.other.?.next(&self.bits);
            const zeros = code >> 4;
            const size: u5 = @intCast(code & 15);
            if (size == 0) {
                if (zeros < 15) return self.nothingAfter(zeros);
                wave += 16;
                continue;
            }
            wave += zeros;
            if (wave > self.to) return error.BrokenJpeg;
            square[order[wave]] = std.math.lossyCast(i16, try self.signed(size) << self.lowest_bit);
            wave += 1;
        }
    }

    /// A square with all of its waves ends without a code for that, so what is found behind it belongs to the next one.
    fn skipWaves(self: *Pass, part: *Part, steps: *const Codes.Steps) !void {
        var wave: usize = 1;
        while (wave < side * side) {
            const ahead = steps.next(&self.bits);
            const after = wave + ahead.waves + @intFromBool(ahead.is_last);
            if (ahead.bits > 0 and after <= side * side) {
                try self.bits.skip(@intCast(ahead.bits));
                if (ahead.is_last) return;
                wave = after;
                continue;
            }

            const code = try part.other.?.next(&self.bits);
            if (code == 0) return;
            try self.bits.skip(@intCast(code & 15));
            wave += (code >> 4) + 1;
        }
        if (wave > side * side) return error.BrokenJpeg;
    }

    /// Nothing more comes in this square, and in a progressive file maybe in many after it.
    fn nothingAfter(self: *Pass, size: u8) !void {
        if (size == 0) return;
        if (!self.is_progressive) return error.BrokenJpeg;
        const more = try self.bits.take(@intCast(size));
        self.nothing_for = (@as(u32, 1) << @intCast(size)) + more - 1;
    }

    /// Every wave that is known gets one more bit, and between them are new ones.
    fn improveWaves(self: *Pass, part: *Part, square: *Square) !void {
        var wave: usize = self.from;
        if (self.nothing_for == 0) while (wave <= self.to) {
            const code = try part.other.?.next(&self.bits);
            const size = code & 15;
            var zeros = code >> 4;
            if (size > 1) return error.BrokenJpeg;
            if (size == 0 and zeros < 15) {
                try self.nothingAfter(zeros);
                self.nothing_for += 1;
                break;
            }
            const new: i16 = if (size == 0) 0 else if (try self.bits.takeOne()) self.step() else -self.step();

            while (wave <= self.to) : (wave += 1) {
                const value = &square[order[wave]];
                if (value.* != 0) {
                    try self.improve(value);
                } else if (zeros == 0) {
                    value.* = new;
                    wave += 1;
                    break;
                } else zeros -= 1;
            }
        };
        if (self.nothing_for == 0) return;

        while (wave <= self.to) : (wave += 1) {
            const value = &square[order[wave]];
            if (value.* != 0) try self.improve(value);
        }
        self.nothing_for -= 1;
    }

    fn improve(self: *Pass, value: *i16) !void {
        if (!try self.bits.takeOne()) return;
        if (value.* & self.step() != 0) return;
        value.* +|= if (value.* > 0) self.step() else -self.step();
    }

    /// Numbers that begin with a 0 are below zero.
    fn signed(self: *Pass, size: u5) !i32 {
        if (size == 0) return 0;
        const value: i32 = @intCast(try self.bits.take(size));
        const half = @as(i32, 1) << (size - 1);
        return if (value >= half) value else value - (half * 2 - 1);
    }
};
