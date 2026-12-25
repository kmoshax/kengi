//! The font files of a game.
const std = @import("std");
const bridge = @import("bridge");
const Font = @import("outlines").Font;
const filesIn = @import("beside.zig").filesIn;
const Dir = std.Io.Dir;

pub const Lettering = struct {
    /// Sorted by name. The game counts them in the same order.
    files: []const bridge.File = &.{},
    fonts: []const Font = &.{},

    /// Nothing when no folder was given.
    pub fn read(arena: std.mem.Allocator, io: std.Io, path: []const u8) !Lettering {
        const files = try filesIn(arena, io, path, ".ttf", bridge.max_fonts);
        const fonts = try arena.alloc(Font, files.len);
        for (fonts, files) |*font, *file| font.* = try readFont(arena, io, file.whole());
        return .{ .files = files, .fonts = fonts };
    }

    fn readFont(arena: std.mem.Allocator, io: std.Io, path: []const u8) !Font {
        const bytes = try Dir.cwd().readFileAlloc(io, path, arena, .unlimited);
        return Font.read(bytes) catch |reason| {
            std.log.err("cannot use the font {s}: {t}", .{ path, reason });
            return reason;
        };
    }

    /// The game reads the same files itself, to know how wide a text is.
    pub fn tell(self: Lettering, shared: *bridge.Shared) void {
        @memcpy(shared.fonts[0..self.files.len], self.files);
        shared.font_count = @intCast(self.files.len);
    }
};
