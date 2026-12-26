//! Looks whether what somebody named on the command line is there, before anything is read.
const std = @import("std");
const Command = @import("command.zig").Command;
const Options = @import("options.zig").Options;

const here = std.Io.Dir.cwd;

pub const Given = struct {
    arena: std.mem.Allocator,
    io: std.Io,

    /// Why nothing can be done with this, or nothing.
    pub fn mistakeIn(self: Given, name: Command.Name, options: Options) !?[]const u8 {
        for (options.libraries) |library| {
            if (self.kindOf(library) != .directory) return try self.say("there is no folder {s} with libraries", .{library});
        }

        const takes_many = name == .check or name == .format;
        const paths = if (takes_many) options.rest else options.rest[0..1];
        for (paths) |path| if (try self.mistakeAt(path, name)) |why| return why;
        return null;
    }

    fn mistakeAt(self: Given, path: []const u8, name: Command.Name) !?[]const u8 {
        const kind = self.kindOf(path) orelse return try self.say("there is no {s}", .{path});
        if (kind == .directory) {
            // Whoever puts files in order does it with everything in there.
            if (name == .format or try self.hasSource(path)) return null;
            return try self.say("nothing in the folder {s} ends in .kf", .{path});
        }
        return if (isSource(path)) null else try self.say("{s} does not end in .kf, so it is nothing for kaf", .{path});
    }

    fn hasSource(self: Given, path: []const u8) !bool {
        var folder = try here().openDir(self.io, path, .{ .iterate = true });
        defer folder.close(self.io);
        var entries = folder.iterate();
        while (try entries.next(self.io)) |entry| if (isSource(entry.name)) return true;
        return false;
    }

    fn isSource(path: []const u8) bool {
        return std.mem.endsWith(u8, path, ".kf");
    }

    fn kindOf(self: Given, path: []const u8) ?std.Io.File.Kind {
        const found = here().statFile(self.io, path, .{}) catch return null;
        return found.kind;
    }

    fn say(self: Given, comptime what: []const u8, with: anytype) ![]const u8 {
        return std.fmt.allocPrint(self.arena, what, with);
    }
};
