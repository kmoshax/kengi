//! What was made of the pictures of one scan, in one file.
const std = @import("std");
const images = @import("images");

/// The pictures that the GPU gets.
pub const Part = enum {
    /// Red, green and blue, and how high it is there. For a sheet, whether there is something at all.
    color,
    /// Which way it looks: to the right and up.
    normal,
    /// How rough it is, and how open to the sky. For a sheet, how much light goes through.
    rest,
};
pub const part_count = std.enums.values(Part).len;

pub const Head = extern struct {
    /// Another number when anything here is made in another way.
    version: u32 = current,
    width: u32,
    height: u32,
    levels: u32,
    /// Of the pictures from which it was made.
    stamp: u64,
    /// Of all its colours, as light.
    average: [3]f32,
    /// Leaves or blades with nothing between them.
    is_sheet: u32,
    /// Straight rows, such as planks, which must not be moved against each other.
    in_rows: u32,
    unused: u32 = 0,

    const current = 2;

    /// Without so many of the largest levels. One always stays.
    pub fn withoutLargest(self: Head, wanted: u32) Head {
        const count = @min(wanted, self.levels - 1);
        var head = self;
        head.width = at(self.width, count);
        head.height = at(self.height, count);
        head.levels -= count;
        return head;
    }

    /// Of all parts, in bytes.
    pub fn size(self: Head) usize {
        return sizeOf(self.width, self.height, self.levels) * part_count;
    }
};

pub const Packed = struct {
    head: Head,
    /// Every level of the first part, the largest first, and then the other parts.
    bytes: []const u8,

    pub fn part(self: Packed, wanted: Part) []const u8 {
        const size = self.bytes.len / part_count;
        return self.bytes[@backingInt(wanted) * size ..][0..size];
    }

    /// It is a part of this one, and freed with it.
    pub fn withoutLargest(self: Packed, wanted: u32) Smaller {
        return .{ .head = self.head.withoutLargest(wanted), .of = self };
    }

    pub const Smaller = struct {
        head: Head,
        of: Packed,

        pub fn part(self: Smaller, wanted: Part) []const u8 {
            const all = self.of.part(wanted);
            return all[all.len - sizeOf(self.head.width, self.head.height, self.head.levels) ..];
        }
    };

    pub fn read(gpa: std.mem.Allocator, io: std.Io, path: []const u8) !Packed {
        const all = try std.Io.Dir.cwd().readFileAllocOptions(io, path, gpa, .unlimited, .@"8", null);
        errdefer gpa.free(all);
        const head = headOf(all) orelse return error.OutdatedFile;
        return .{ .head = head, .bytes = all[@sizeOf(Head)..] };
    }

    pub fn free(self: Packed, gpa: std.mem.Allocator) void {
        const start: [*]align(8) const u8 = @alignCast(self.bytes.ptr - @sizeOf(Head));
        gpa.free(start[0 .. @sizeOf(Head) + self.bytes.len]);
    }

    /// Nothing when it was cut off, or made in another way than now.
    fn headOf(all: []const u8) ?Head {
        if (all.len < @sizeOf(Head)) return null;
        const head = std.mem.bytesToValue(Head, all[0..@sizeOf(Head)]);
        const is_whole = head.version == Head.current and all.len == @sizeOf(Head) + head.size();
        return if (is_whole) head else null;
    }

    pub fn readHead(io: std.Io, path: []const u8) ?Head {
        var file = std.Io.Dir.cwd().openFile(io, path, .{}) catch return null;
        defer file.close(io);
        var bytes: [@sizeOf(Head)]u8 = undefined;
        const count = file.readPositionalAll(io, &bytes, 0) catch return null;
        const head = std.mem.bytesToValue(Head, &bytes);
        return if (count == bytes.len and head.version == Head.current) head else null;
    }
};

/// Of all levels of one part.
pub fn sizeOf(width: u32, height: u32, levels: u32) usize {
    var size: usize = 0;
    for (0..levels) |level| size += images.packedSize(at(width, level), at(height, level));
    return size;
}

fn at(length: u32, level: usize) u32 {
    return @max(1, std.math.shr(u32, length, level));
}
