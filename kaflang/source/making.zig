//! Lets Zig make a program of the file that was written for it, unless that was done before.
const std = @import("std");
const Module = @import("check/modules.zig").Module;

const current = std.Io.Dir.cwd;

/// `safe` takes longer to make and runs faster. Both stop at what is broken.
pub const Speed = enum { debug, safe };

pub const Making = struct {
    arena: std.mem.Allocator,
    io: std.Io,
    /// The program that comes out. Its Zig file has the same name with `.zig` behind it.
    finished: []const u8,
    /// Written in Zig, and used by the program.
    libraries: []const *Module,
    speed: Speed,

    /// Gives what Zig has to say against it, or nothing when all is well.
    pub fn make(self: Making, text: []const u8) !?[]const u8 {
        const words = try self.zigWords();
        const made_from = try self.fingerprint(text, words);
        if (self.isMadeFrom(made_from)) return null;

        const mark = try self.besides(".made");
        current().deleteFile(self.io, mark) catch {};
        try current().writeFile(self.io, .{ .sub_path = try self.besides(".zig"), .data = text });

        var version = self.io.async(zigVersion, .{self});
        const result = try std.process.run(self.arena, self.io, .{ .argv = words });
        const made_by = try version.await(self.io);
        const is_good = result.term == .exited and result.term.exited == 0;
        if (!is_good) return result.stderr;

        const both = try std.mem.concat(self.arena, u8, &.{ made_from, made_by });
        try current().writeFile(self.io, .{ .sub_path = mark, .data = both });
        return null;
    }

    fn besides(self: Making, ending: []const u8) ![]const u8 {
        return std.mem.concat(self.arena, u8, &.{ self.finished, ending });
    }

    fn zigWords(self: Making) ![]const []const u8 {
        var words: std.ArrayList([]const u8) = .empty;
        const mode = try std.fmt.allocPrint(self.arena, "-O{t}", .{self.speed});
        const target = try std.fmt.allocPrint(self.arena, "-femit-bin={s}", .{self.finished});
        try words.appendSlice(self.arena, &.{ "zig", "build-exe", mode, target });
        for (self.libraries) |module| try words.appendSlice(self.arena, &.{ "--dep", module.name });
        try words.append(self.arena, try std.fmt.allocPrint(self.arena, "-Mmain={s}.zig", .{self.finished}));
        for (self.libraries) |module| try self.addLibrary(&words, module);
        return words.items;
    }

    /// Its Zig file has the name of its folder, and may use the core library.
    fn addLibrary(self: Making, words: *std.ArrayList([]const u8), module: *const Module) !void {
        const is_core = std.mem.eql(u8, module.name, "core");
        if (!is_core) try words.appendSlice(self.arena, &.{ "--dep", "core" });
        const file = try std.fmt.allocPrint(self.arena, "-M{s}={s}/{s}.zig", .{ module.name, module.path, module.name });
        try words.append(self.arena, file);
    }

    fn isMadeFrom(self: Making, made_from: []const u8) bool {
        current().access(self.io, self.finished, .{}) catch return false;
        const mark = self.besides(".made") catch return false;
        const before = current().readFileAlloc(self.io, mark, self.arena, .limited(256)) catch return false;
        if (!std.mem.startsWith(u8, before, made_from)) return false;

        const made_by = self.zigVersion() catch return false;
        return std.mem.eql(u8, before[made_from.len..], made_by);
    }

    fn zigVersion(self: Making) anyerror![]const u8 {
        const result = try std.process.run(self.arena, self.io, .{ .argv = &.{ "zig", "version" } });
        return result.stdout;
    }

    /// Changes with everything that the program is made of, except Zig itself.
    fn fingerprint(self: Making, text: []const u8, words: []const []const u8) ![]const u8 {
        var hasher: std.hash.Wyhash = .init(0);
        hasher.update(text);
        for (words) |word| hasher.update(word);
        for (self.libraries) |module| try self.addFiles(&hasher, module.path);
        return std.fmt.allocPrint(self.arena, "{x:0>16} ", .{hasher.final()});
    }

    /// Everything that is written in Zig there.
    fn addFiles(self: Making, hasher: *std.hash.Wyhash, path: []const u8) !void {
        var folder = try current().openDir(self.io, path, .{ .iterate = true });
        defer folder.close(self.io);
        var walker = try folder.walk(self.arena);
        while (try walker.next(self.io)) |entry| {
            if (entry.kind != .file or !std.mem.endsWith(u8, entry.basename, ".zig")) continue;
            hasher.update(entry.path);
            hasher.update(try entry.dir.readFileAlloc(self.io, entry.basename, self.arena, .unlimited));
        }
    }
};
