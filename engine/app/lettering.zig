//! The font files of a game.
const std = @import("std");
const bridge = @import("bridge");
const Font = @import("outlines").Font;
const Dir = std.Io.Dir;

pub const Lettering = struct {
    /// Sorted by name. The game counts them in the same order.
    files: []const bridge.FontFile = &.{},
    fonts: []const Font = &.{},

    /// Nothing when no folder was given.
    pub fn read(arena: std.mem.Allocator, io: std.Io, path: []const u8) !Lettering {
        if (path.len == 0) return .{};
        var folder = try Dir.cwd().openDir(io, path, .{ .iterate = true });
        defer folder.close(io);

        var files: std.ArrayList(bridge.FontFile) = .empty;
        var entries = folder.iterate();
        while (try entries.next(io)) |entry| {
            if (!std.mem.endsWith(u8, entry.name, ".ttf")) continue;
            const file = try files.addOne(arena);
            file.* = .{};
            _ = std.fmt.bufPrint(file.path[0 .. file.path.len - 1], "{s}/{s}", .{ path, entry.name }) catch return error.NameTooLong;
        }
        if (files.items.len > bridge.max_fonts) return error.TooManyFonts;
        std.mem.sort(bridge.FontFile, files.items, {}, comesFirst);

        const fonts = try arena.alloc(Font, files.items.len);
        for (fonts, files.items) |*font, *file| font.* = try readFont(arena, io, std.mem.sliceTo(&file.path, 0));
        return .{ .files = files.items, .fonts = fonts };
    }

    fn readFont(arena: std.mem.Allocator, io: std.Io, path: []const u8) !Font {
        const bytes = try Dir.cwd().readFileAlloc(io, path, arena, .unlimited);
        return Font.read(bytes) catch |reason| {
            std.log.err("cannot use the font {s}: {t}", .{ path, reason });
            return reason;
        };
    }

    fn comesFirst(_: void, a: bridge.FontFile, b: bridge.FontFile) bool {
        return std.mem.lessThan(u8, &a.path, &b.path);
    }

    /// The game reads the same files itself, to know how wide a text is.
    pub fn tell(self: Lettering, shared: *bridge.Shared) void {
        @memcpy(shared.fonts[0..self.files.len], self.files);
        shared.font_count = @intCast(self.files.len);
    }
};
