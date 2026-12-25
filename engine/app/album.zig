//! The pictures of a game.
const std = @import("std");
const bridge = @import("bridge");
const images = @import("images");
const filesIn = @import("beside.zig").filesIn;

pub const Album = struct {
    /// The game counts them in the same order.
    files: []const bridge.File = &.{},
    pictures: []const images.Picture = &.{},

    pub fn read(arena: std.mem.Allocator, io: std.Io, path: []const u8) !Album {
        const files = try filesIn(arena, io, path, ".png", bridge.max_pictures);
        const pictures = try arena.alloc(images.Picture, files.len);
        for (pictures, files) |*picture, *file| {
            const bytes = try std.Io.Dir.cwd().readFileAlloc(io, file.whole(), arena, .unlimited);
            picture.* = images.read(arena, bytes) catch |reason| {
                std.log.err("cannot use the picture {s}: {t}", .{ file.whole(), reason });
                return reason;
            };
        }
        return .{ .files = files, .pictures = pictures };
    }

    pub fn tell(self: Album, shared: *bridge.Shared) void {
        @memcpy(shared.pictures[0..self.files.len], self.files);
        shared.picture_count = @intCast(self.files.len);
    }
};
