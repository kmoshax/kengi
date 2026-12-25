//! The pictures of a game.
const std = @import("std");
const bridge = @import("bridge");
const images = @import("images");
const draw = @import("renderer");
const filesIn = @import("beside.zig").filesIn;

pub const Album = struct {
    /// The game counts them in the same order.
    files: []const bridge.File = &.{},
    pictures: []const draw.Shown = &.{},

    /// The relief of `dial.png` is `dial-relief.png` beside it.
    const relief_ending = "-relief.png";

    pub fn read(arena: std.mem.Allocator, io: std.Io, path: []const u8) !Album {
        const all = try filesIn(arena, io, path, ".png", bridge.max_pictures * 2);
        var files: std.ArrayList(bridge.File) = .empty;
        var pictures: std.ArrayList(draw.Shown) = .empty;
        for (all) |file| {
            if (std.mem.endsWith(u8, file.whole(), relief_ending)) continue;
            if (files.items.len == bridge.max_pictures) return error.TooManyPictures;

            const relief = try std.mem.concat(arena, u8, &.{ file.whole()[0 .. file.whole().len - ".png".len], relief_ending });
            try files.append(arena, file);
            try pictures.append(arena, .{
                .color = try open(arena, io, file.whole()),
                .relief = if (has(all, relief)) try open(arena, io, relief) else null,
            });
        }
        return .{ .files = files.items, .pictures = pictures.items };
    }

    fn has(files: []const bridge.File, path: []const u8) bool {
        for (files) |*file| if (std.mem.eql(u8, file.whole(), path)) return true;
        return false;
    }

    fn open(arena: std.mem.Allocator, io: std.Io, path: []const u8) !images.Picture {
        const bytes = try std.Io.Dir.cwd().readFileAlloc(io, path, arena, .unlimited);
        return images.read(arena, bytes) catch |reason| {
            std.log.err("cannot use the picture {s}: {t}", .{ path, reason });
            return reason;
        };
    }

    pub fn tell(self: Album, shared: *bridge.Shared) void {
        @memcpy(shared.pictures[0..self.files.len], self.files);
        shared.picture_count = @intCast(self.files.len);
    }
};
