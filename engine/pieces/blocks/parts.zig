//! The land in parts of 32 by 32 columns, and each column as runs of equal blocks from the floor up.
const std = @import("std");

/// Columns along each side of a part. Around them lies one more, so that nobody has to ask the neighbours.
pub const wide = 32;
pub const with_edge = wide + 2;
const column_count = with_edge * with_edge;

/// The most blocks above each other, because a height has 8 bits.
pub const highest = 256;

/// Each level has columns twice as wide as the one before. The first has whole blocks, the last columns of 256 metres.
pub const levels = 9;

/// Which part of the land, counted in parts of its level.
pub const Key = packed struct(u64) {
    x: i28,
    z: i28,
    level: u8,

    /// No part has it.
    pub const none: Key = .{ .x = 0, .z = 0, .level = 255 };

    /// The part that holds the blocks at x and z.
    pub fn at(level: u8, x: i32, z: i32) Key {
        const shift: u5 = @intCast(5 + level);
        return .{ .x = @intCast(x >> shift), .z = @intCast(z >> shift), .level = level };
    }

    /// How wide a column is, in blocks.
    pub fn scale(self: Key) i32 {
        return @as(i32, 1) << @intCast(self.level);
    }

    pub fn size(self: Key) i32 {
        return wide * self.scale();
    }

    /// The lowest x and z.
    pub fn corner(self: Key) [2]i32 {
        return .{ self.x * self.size(), self.z * self.size() };
    }

    /// One of the four that lie in it.
    pub fn child(self: Key, number: u2) Key {
        return .{ .x = self.x * 2 + (number & 1), .z = self.z * 2 + (number >> 1), .level = self.level - 1 };
    }

    pub fn parent(self: Key) Key {
        return .{ .x = self.x >> 1, .z = self.z >> 1, .level = self.level + 1 };
    }

    pub fn beside(self: Key, x: i28, z: i28) Key {
        return .{ .x = self.x + x, .z = self.z + z, .level = self.level };
    }
};

/// Equal blocks above each other. It begins where the run below it ends.
pub const Run = packed struct(u16) { kind: u8, last: u8 };

/// Memory that nobody wrote to costs nothing, so there is room for the worst that a game can make.
pub const Part = extern struct {
    /// Where the runs of each column begin, and at the end where the last one ends.
    starts: [column_count + 1]u32,
    runs: [column_count * highest]Run,

    /// From -1 to 32 in both directions. Above its last run there is only air.
    pub fn column(self: *const Part, x: i32, z: i32) []const Run {
        const number: usize = @intCast(x + 1 + with_edge * (z + 1));
        return self.runs[self.starts[number]..self.starts[number + 1]];
    }

    pub fn copyFrom(self: *Part, other: *const Part) void {
        self.starts = other.starts;
        const count = other.starts[column_count];
        @memcpy(self.runs[0..count], other.runs[0..count]);
    }

    pub fn hash(self: *const Part) u64 {
        const starts = std.hash.Wyhash.hash(0, std.mem.sliceAsBytes(&self.starts));
        return std.hash.Wyhash.hash(starts, std.mem.sliceAsBytes(self.runs[0..self.starts[column_count]]));
    }

    /// Puts one other block into a column, and moves everything behind it.
    pub fn put(self: *Part, x: i32, z: i32, y: u8, kind: u8) void {
        var blocks: [highest]u8 = undefined;
        write(self.column(x, z), &blocks);
        blocks[y] = kind;
        var new: [highest]Run = undefined;
        const runs = runsOf(&blocks, &new);

        const number: usize = @intCast(x + 1 + with_edge * (z + 1));
        const old_end = self.starts[number + 1];
        const new_end = self.starts[number] + @as(u32, @intCast(runs.len));
        const end = self.starts[column_count];
        @memmove(self.runs[new_end..][0 .. end - old_end], self.runs[old_end..end]);
        @memcpy(self.runs[self.starts[number]..new_end], runs);
        for (self.starts[number + 1 ..]) |*start| start.* = start.* - old_end + new_end;
    }
};

/// Fills a part column by column, in the order in which they lie.
pub const Packer = struct {
    part: *Part,
    column: usize = 0,

    pub fn init(part: *Part) Packer {
        part.starts[0] = 0;
        return .{ .part = part };
    }

    pub fn add(self: *Packer, blocks: []const u8) void {
        const start = self.part.starts[self.column];
        const runs = runsOf(blocks, self.part.runs[start..][0..highest]);
        self.column += 1;
        self.part.starts[self.column] = start + @as(u32, @intCast(runs.len));
    }
};

fn runsOf(blocks: []const u8, out: *[highest]Run) []Run {
    var count: usize = 0;
    var first: usize = 0;
    while (first < blocks.len) {
        const kind = blocks[first];
        var end = first + 1;
        while (end < blocks.len and blocks[end] == kind) end += 1;

        const is_open_sky = end == blocks.len and kind == 0;
        if (is_open_sky) break;
        out[count] = .{ .kind = kind, .last = @intCast(end - 1) };
        count += 1;
        first = end;
    }
    return out[0..count];
}

/// The other way round.
pub fn write(runs: []const Run, blocks: []u8) void {
    var first: usize = 0;
    for (runs) |run| {
        const end = @as(usize, run.last) + 1;
        @memset(blocks[first..end], run.kind);
        first = end;
    }
    @memset(blocks[first..], 0);
}

pub fn kindAt(runs: []const Run, y: i32) u8 {
    for (runs) |run| if (y <= run.last) return run.kind;
    return 0;
}
