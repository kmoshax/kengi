//! Formats files where they are.
const std = @import("std");
const format = @import("format.zig").format;
const Mistakes = @import("../source.zig").Mistakes;
const Source = @import("../source.zig").Source;

const Dir = std.Io.Dir;

pub const Files = struct {
    arena: std.mem.Allocator,
    io: std.Io,
    out: *std.Io.Writer,
    mistakes: Mistakes,

    /// A file, or everything in a folder. Names those that changed.
    pub fn formatAll(self: *Files, path: []const u8) !void {
        if (std.mem.endsWith(u8, path, ".kf")) return self.formatOne(path);

        var folder = try Dir.cwd().openDir(self.io, path, .{ .iterate = true });
        defer folder.close(self.io);
        var walker = try folder.walk(self.arena);
        while (try walker.next(self.io)) |entry| {
            const is_code = entry.kind == .file and std.mem.endsWith(u8, entry.basename, ".kf");
            if (is_code) try self.formatOne(try std.fs.path.join(self.arena, &.{ path, entry.path }));
        }
    }

    fn formatOne(self: *Files, path: []const u8) !void {
        const text = try Dir.cwd().readFileAlloc(self.io, path, self.arena, .unlimited);
        const source = try self.arena.create(Source);
        source.* = .{ .path = path, .text = text };

        const count = self.mistakes.list.items.len;
        const formatted = try format(self.arena, source, &self.mistakes) orelse {
            for (self.mistakes.list.items[count..]) |mistake| try self.out.print("{f}", .{mistake});
            return;
        };
        if (std.mem.eql(u8, text, formatted)) return;

        try Dir.cwd().writeFile(self.io, .{ .sub_path = path, .data = formatted });
        try self.out.print("{s}\n", .{path});
    }
};
