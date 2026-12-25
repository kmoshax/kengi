//! The pictures of a game.
const std = @import("std");
const bridge = @import("bridge");
const images = @import("images");
const draw = @import("renderer");
const filesIn = @import("beside.zig").filesIn;

pub const Album = struct {
    /// The game counts them in the same order.
    files: []const bridge.File = &.{},
    reliefs: []const ?[]const u8 = &.{},

    /// The relief of `dial.png` is `dial-relief.png` beside it.
    const relief_ending = "-relief.png";

    /// Only finds out what there is.
    pub fn list(arena: std.mem.Allocator, io: std.Io, path: []const u8) !Album {
        const all = try filesIn(arena, io, path, ".png", bridge.max_pictures * 2);
        var files: std.ArrayList(bridge.File) = .empty;
        var reliefs: std.ArrayList(?[]const u8) = .empty;
        for (all) |file| {
            if (std.mem.endsWith(u8, file.whole(), relief_ending)) continue;
            if (files.items.len == bridge.max_pictures) return error.TooManyPictures;

            const relief = try std.fmt.allocPrint(arena, "{s}{s}", .{ file.whole()[0 .. file.whole().len - ".png".len], relief_ending });
            try files.append(arena, file);
            try reliefs.append(arena, if (has(all, relief)) relief else null);
        }
        return .{ .files = files.items, .reliefs = reliefs.items };
    }

    /// Ready to be shown. Whoever asked frees it.
    pub fn read(self: Album, gpa: std.mem.Allocator, io: std.Io, number: usize) !draw.Shown {
        var scratch: std.heap.ArenaAllocator = .init(gpa);
        defer scratch.deinit();
        const arena = scratch.allocator();
        const relief = if (self.reliefs[number]) |path| try open(arena, io, path) else null;
        return .init(gpa, try open(arena, io, self.files[number].whole()), relief);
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
