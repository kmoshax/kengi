//! What was made of the pictures of one scan, in one file.
const std = @import("std");
const images = @import("images");

/// The pictures that the GPU gets. A painted one has only the first, and the second when a part of it stands out.
pub const Part = enum {
    /// Red, green and blue, and what `Fourth` says. For a painted one, whether its second scan or its glass is there.
    color,
    /// Which way it looks: to the right and up.
    normal,
    /// How rough it is, and how open to the sky. For a sheet, how much light goes through.
    rest,
};

/// Of a folder of pictures, with zeros after it.
pub const Name = [48]u8;
pub const nobody: Name = @splat(0);

pub fn nameOf(text: []const u8) !Name {
    if (text.len >= nobody.len) return error.NameIsTooLong;
    var name = nobody;
    @memcpy(name[0..text.len], text);
    return name;
}

pub fn textOf(name: *const Name) []const u8 {
    return std.mem.sliceTo(name, 0);
}

/// How its parts belong together.
pub const Order = enum(u32) {
    /// Any part of it may be moved and turned.
    none,
    /// It has a way to go, such as wood: it may be moved, but not turned.
    grain,
    /// Straight rows, such as planks and bricks: it stays as it is.
    rows,
};

/// What is kept beside the three numbers of a colour.
pub const Fourth = enum(u32) {
    height,
    /// Whether there is something at all: there is nothing in some places, such as between leaves and wires.
    cover,
    /// How much of it is bare metal.
    metal,
    /// The same as `cover`, for something thin that light comes through.
    leaf,
};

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
    fourth: Fourth,
    order: Order,
    /// How many metres it is from left to right. 0 when nobody has said it.
    wide: f32,
    part_count: u32,
    /// A painted picture has panes of glass somewhere, and there is so much light behind them.
    has_glass: u32 = 0,
    shining: f32 = 0,
    /// So many of the largest levels are still to be made. The size is that of the whole.
    missing: u32 = 0,
    /// The scan under a painted picture, and the one under its second thing.
    over: Name = nobody,
    second: Name = nobody,

    const current = 7;

    pub fn isPainted(self: *const Head) bool {
        return self.over[0] != 0;
    }

    /// Without so many of the largest levels. One always stays.
    pub fn withoutLargest(self: Head, wanted: u32) Head {
        const count = @min(wanted, self.levels - 1);
        var head = self;
        head.width = at(self.width, count);
        head.height = at(self.height, count);
        head.levels -= count;
        return head;
    }

    /// Of all parts with all their levels, in bytes.
    pub fn size(self: Head) usize {
        return sizeOf(self.width, self.height, self.levels) * self.part_count;
    }

    /// Of what is made of it.
    pub fn madeSize(self: Head) usize {
        return self.withoutLargest(self.missing).size();
    }
};

pub const Packed = struct {
    head: Head,
    /// Every level of the first part that is made, the largest first, and then those of the next.
    bytes: []const u8,

    pub fn part(self: Packed, wanted: Part) []const u8 {
        const size = self.bytes.len / self.head.part_count;
        return self.bytes[@backingInt(wanted) * size ..][0..size];
    }

    /// What is missing anyway counts too. It is a part of this one, and freed with it.
    pub fn withoutLargest(self: Packed, wanted: u32) Smaller {
        return .{ .head = self.head.withoutLargest(@max(wanted, self.head.missing)), .of = self };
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
        const is_whole = head.version == Head.current and all.len == @sizeOf(Head) + head.madeSize();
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
