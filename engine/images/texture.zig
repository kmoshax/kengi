const std = @import("std");
const hot = @import("hot");
const bc7 = @import("bc7.zig");
const squares = @import("squares.zig");
const Picture = @import("picture.zig").Picture;

/// A picture as the GPU wants it: packed, with smaller copies for far away.
pub const Texture = struct {
    width: u32,
    height: u32,
    levels: u32,
    holds: Holds,
    /// Every level, the largest first.
    bytes: []const u8,

    pub const Holds = enum { colors, numbers };

    pub const make = hot.function("Texture.make", makeNow);

    fn makeNow(gpa: std.mem.Allocator, picture: Picture, holds: Holds, largest: u32) std.mem.Allocator.Error!Texture {
        var level = try copyOf(gpa, picture);
        defer level.free(gpa);
        while (@max(level.width, level.height) > largest) try shrink(gpa, &level);

        const width = level.width;
        const height = level.height;
        var bytes: std.ArrayList(u8) = .empty;
        errdefer bytes.deinit(gpa);

        var levels: u32 = 1;
        while (true) : (levels += 1) {
            bc7.pack(level, try bytes.addManyAsSlice(gpa, squares.packedSize(level.width, level.height)));
            if (level.width <= squares.side and level.height <= squares.side) break;
            try shrink(gpa, &level);
        }
        return .{ .width = width, .height = height, .levels = levels, .holds = holds, .bytes = try bytes.toOwnedSlice(gpa) };
    }

    fn copyOf(gpa: std.mem.Allocator, picture: Picture) !Picture {
        return .{ .width = picture.width, .height = picture.height, .pixels = try gpa.dupe([4]u8, picture.pixels) };
    }

    fn shrink(gpa: std.mem.Allocator, picture: *Picture) !void {
        const smaller = try picture.halved(gpa);
        picture.free(gpa);
        picture.* = smaller;
    }
};
