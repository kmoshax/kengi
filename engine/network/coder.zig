//! Writes answers to questions with yes and no, each in as little room as it deserves: one that is as good as certain takes a hundredth of
//! a bit. Both sides learn from the answers so far what to expect of the next one, so nothing about it has to be sent.
//!
//! The message is one long number between 0 and 1. Each answer keeps a part of the range that is left, as large as the answer was likely.
//! This is the coder of LZMA, but with more exact chances, which learn quickly at first and then more slowly, because messages are short.
const std = @import("std");

/// How likely a yes is.
pub const Chance = struct {
    /// In 65536ths.
    yes: u16 = half,
    /// How many answers it has learnt from, or as good as.
    seen: u16 = 0,

    const half = 1 << 15;
    /// Nothing is ever certain.
    const least = 1 << 7;
    /// From then on it forgets as quickly as it learns.
    const longest_memory = 24;

    /// How far to go towards each answer.
    const steps = all: {
        var all: [longest_memory + 1]i32 = undefined;
        for (&all, 0..) |*step, seen| step.* = @intFromFloat(65536.0 / (@as(f32, seen) + 1.5));
        break :all all;
    };

    fn learn(self: *Chance, is_yes: bool) void {
        const goal: i32 = if (is_yes) 65536 - least else least;
        const way = goal - self.yes;
        self.yes = @intCast(self.yes + (@as(i64, way) * steps[self.seen] >> 16));
        self.seen = @min(self.seen + 1, longest_memory);
    }
};

/// How likely each number below `most` is, which is a power of two. Each question halves what is still possible.
pub fn Tree(comptime most: u32) type {
    return struct {
        chances: [most]Chance = @splat(.{}),

        const levels = std.math.log2_int(u32, most);
    };
}

/// Below this the range is too small to be divided well, so the highest byte of the number is settled.
const smallest_range = 1 << 24;

pub const Writer = struct {
    /// With room for all of it.
    out: []u8,
    len: usize = 0,
    low: u32 = 0,
    range: u32 = std.math.maxInt(u32),

    pub fn answer(self: *Writer, chance: *Chance, is_yes: bool) void {
        const part = (self.range >> 16) * chance.yes;
        if (is_yes) self.keep(0, part) else self.keep(part, self.range - part);
        chance.learn(is_yes);
    }

    /// Bits of which nothing can be known.
    pub fn bits(self: *Writer, value: u64, count: u32) void {
        var left = count;
        while (left > 0) {
            const now = @min(left, 16);
            left -= now;
            const part = self.range >> @intCast(now);
            self.keep(part * @as(u32, @intCast(value >> @intCast(left) & (@as(u64, 1) << @intCast(now)) - 1)), part);
        }
    }

    pub fn choice(self: *Writer, tree: anytype, value: u32) void {
        const levels = @TypeOf(tree.*).levels;
        var node: u32 = 1;
        for (0..levels) |level| {
            const is_yes = value >> @intCast(levels - 1 - level) & 1 != 0;
            self.answer(&tree.chances[node], is_yes);
            node = node * 2 + @intFromBool(is_yes);
        }
    }

    /// Anything but 0. What is learnt is how many bits it has.
    pub fn number(self: *Writer, lengths: anytype, value: u64) void {
        const length = 63 - @as(u32, @clz(value));
        self.choice(lengths, length);
        self.bits(value, length);
    }

    fn keep(self: *Writer, from: u32, range: u32) void {
        const low, const has_more = @addWithOverflow(self.low, from);
        if (has_more == 1) self.carry();
        self.low = low;
        self.range = range;
        while (self.range < smallest_range) {
            self.settle();
            self.range <<= 8;
        }
    }

    fn settle(self: *Writer) void {
        self.out[self.len] = @intCast(self.low >> 24);
        self.len += 1;
        self.low <<= 8;
    }

    fn carry(self: *Writer) void {
        var at = self.len - 1;
        while (self.out[at] == 255) : (at -= 1) self.out[at] = 0;
        self.out[at] += 1;
    }

    /// The shortest number within the range. Whoever reads finds zeros after it.
    pub fn done(self: *Writer) []const u8 {
        self.keep(smallest_range - 1, smallest_range);
        self.settle();
        return self.out[0..self.len];
    }
};

/// Whatever the bytes are, it reads something, so it has to be asked whether it `isOver` before all of that is believed.
pub const Reader = struct {
    data: []const u8,
    at: usize = 0,
    range: u32 = std.math.maxInt(u32),
    /// The number of the message, from the beginning of the range.
    value: u32 = 0,

    pub fn of(data: []const u8) Reader {
        var self: Reader = .{ .data = data };
        for (0..4) |_| self.value = self.value << 8 | self.next();
        return self;
    }

    fn next(self: *Reader) u8 {
        defer self.at += 1;
        return if (self.at < self.data.len) self.data[self.at] else 0;
    }

    /// Whether more was read than there is. It always looks three bytes ahead.
    pub fn isOver(self: *const Reader) bool {
        return self.at > self.data.len + 3;
    }

    pub fn answer(self: *Reader, chance: *Chance) bool {
        const part = (self.range >> 16) * chance.yes;
        const is_yes = self.value < part;
        if (is_yes) self.keep(0, part) else self.keep(part, self.range - part);
        chance.learn(is_yes);
        return is_yes;
    }

    pub fn bits(self: *Reader, count: u32) u64 {
        var value: u64 = 0;
        var left = count;
        while (left > 0) {
            const now = @min(left, 16);
            left -= now;
            const part = self.range >> @intCast(now);
            const found = @min(self.value / part, (@as(u32, 1) << @intCast(now)) - 1);
            self.keep(part * found, part);
            value = value << @intCast(now) | found;
        }
        return value;
    }

    pub fn choice(self: *Reader, tree: anytype) u32 {
        const levels = @TypeOf(tree.*).levels;
        var node: u32 = 1;
        for (0..levels) |_| node = node * 2 + @intFromBool(self.answer(&tree.chances[node]));
        return node - (1 << levels);
    }

    pub fn number(self: *Reader, lengths: anytype) u64 {
        const length = self.choice(lengths);
        return @as(u64, 1) << @intCast(length) | self.bits(length);
    }

    fn keep(self: *Reader, from: u32, range: u32) void {
        self.value -%= from;
        self.range = range;
        while (self.range < smallest_range) {
            self.value = self.value << 8 | self.next();
            self.range <<= 8;
        }
    }
};
