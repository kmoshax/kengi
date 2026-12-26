//! What `kaf` does with a program: understands it, writes it as Zig, and lets Zig make it.
const std = @import("std");
const lines = @import("write/lines.zig");
const Checker = @import("check/checker.zig").Checker;
const Files = @import("format/files.zig").Files;
const Making = @import("making.zig").Making;
const Mistakes = @import("source.zig").Mistakes;
const Modules = @import("check/modules.zig").Modules;
const Program = @import("check/program.zig").Program;
const Source = @import("source.zig").Source;
const Speed = @import("making.zig").Speed;
const zig = @import("write/zig.zig");

const current = std.Io.Dir.cwd;

/// Nobody reads more at once.
const most_mistakes = 100;

pub const Command = struct {
    arena: std.mem.Allocator,
    io: std.Io,
    out: *std.Io.Writer,
    /// The folder of kaflang.
    home: []const u8,
    /// Folders with more libraries than those of kaflang.
    libraries: []const []const u8 = &.{},

    pub const Name = enum { run, build, check, format, write, self };

    /// A file or a folder, or text that is in no file.
    pub const Written = union(enum) { path: []const u8, source: *const Source };

    /// Where the Zig file and the finished program go, and what they are called.
    const Place = struct { folder: []const u8, name: []const u8 };

    pub fn check(self: Command, paths: []const [:0]const u8) !u8 {
        var is_good = true;
        for (paths) |path| {
            if (try self.understand(.{ .path = path })) |program| {
                for (program.notes) |note| try self.out.print("{f}", .{note});
            } else is_good = false;
        }
        if (is_good) try self.out.print("ok\n", .{});
        return if (is_good) 0 else 1;
    }

    pub fn format(self: Command, paths: []const [:0]const u8) !u8 {
        var files: Files = .{ .arena = self.arena, .io = self.io, .out = self.out, .mistakes = .{ .arena = self.arena } };
        for (paths) |path| try files.formatAll(path);
        return if (files.mistakes.list.items.len == 0) 0 else 1;
    }

    pub fn run(self: Command, path: []const u8, arguments: []const [:0]const u8) !u8 {
        const finished = try self.make(.{ .path = path }, try self.placeFor(path), .debug, .usual) orelse return 1;
        try self.out.flush();

        const words = try std.mem.concat(self.arena, []const u8, &.{ &.{finished}, arguments });
        var child = try std.process.spawn(self.io, .{ .argv = words });
        return switch (try child.wait(self.io)) {
            .exited => |status| status,
            else => 1,
        };
    }

    pub fn build(self: Command, path: []const u8) !u8 {
        const finished = try self.make(.{ .path = path }, try self.placeFor(path), .safe, .usual) orelse return 1;
        try self.out.print("{s}\n", .{finished});
        return 0;
    }

    /// Only the Zig file, for whoever makes the program of it.
    pub fn write(self: Command, path: []const u8, to: []const u8) !u8 {
        const program = try self.understand(.{ .path = path }) orelse return 1;
        if (!try self.canBeMade(program)) return 1;

        const text = try zig.write(self.arena, program, .elsewhere);
        const before = current().readFileAlloc(self.io, to, self.arena, .unlimited) catch "";
        if (std.mem.eql(u8, text, before)) return 0;

        try current().createDirPath(self.io, std.fs.path.dirname(to) orelse ".");
        try current().writeFile(self.io, .{ .sub_path = to, .data = text });
        return 0;
    }

    /// Everything that a program prints, or what is wrong with it, also with its memory.
    pub fn printedBy(self: Command, written: Written, name: []const u8) ![]const u8 {
        var said: std.Io.Writer.Allocating = .init(self.arena);
        var quiet = self;
        quiet.out = &said.writer;
        const place: Place = .{ .folder = try self.pathOf(&.{ self.home, ".made" }), .name = name };
        const finished = try quiet.make(written, place, .debug, .watched) orelse return said.written();

        const result = try std.process.run(self.arena, self.io, .{ .argv = &.{finished} });
        return std.mem.concat(self.arena, u8, &.{ result.stdout, result.stderr });
    }

    /// Nothing when there are mistakes, which are said then.
    fn understand(self: Command, written: Written) !?*const Program {
        var mistakes: Mistakes = .{ .arena = self.arena };
        const library = try self.pathOf(&.{ self.home, "library" });
        const libraries = try std.mem.concat(self.arena, []const u8, &.{ &.{library}, self.libraries });
        var modules: Modules = .{ .arena = self.arena, .io = self.io, .mistakes = &mistakes, .libraries = libraries };
        const core_folder = try self.pathOf(&.{ library, "core" });
        const core = try modules.library("core", core_folder);
        const main = switch (written) {
            // Read once more, its types would be others than those that texts and lists have.
            .path => |path| if (try self.isSame(path, core_folder)) core else try modules.program(path),
            .source => |source| try modules.text(source),
        };

        const checker = try self.arena.create(Checker);
        checker.* = .init(self.arena, &mistakes, core);
        const is_read = mistakes.list.items.len == 0;
        if (is_read) try checker.check(main);

        if (mistakes.list.items.len == 0) return &checker.program;

        mistakes.sort();
        const some = mistakes.list.items[0..@min(mistakes.list.items.len, most_mistakes)];
        for (some) |mistake| try self.out.print("{f}", .{mistake});
        const left = mistakes.list.items.len - some.len;
        if (left > 0) try self.out.print("and {d} more\n", .{left});
        return null;
    }

    fn isSame(self: Command, path: []const u8, other: []const u8) !bool {
        const real = current().realPathFileAlloc(self.io, path, self.arena) catch return false;
        return std.mem.eql(u8, real, try current().realPathFileAlloc(self.io, other, self.arena));
    }

    fn canBeMade(self: Command, program: *const Program) !bool {
        if (program.main == null) {
            try self.out.print("there is no fn main( ) to begin with\n", .{});
            return false;
        }
        for (try zig.libraries(self.arena, program)) |module| if (module.root.is_program) {
            try self.out.print("{s} has something native, and only a library can have that. Whoever makes the program finds it with --library\n", .{module.path});
            return false;
        };
        return true;
    }

    /// Gives the finished program.
    fn make(self: Command, written: Written, place: Place, speed: Speed, purpose: zig.Purpose) !?[]const u8 {
        const program = try self.understand(written) orelse return null;
        if (!try self.canBeMade(program)) return null;

        const text = try zig.write(self.arena, program, purpose);
        try current().createDirPath(self.io, place.folder);

        const finished = try self.pathOf(&.{ place.folder, place.name });
        const libraries = try zig.libraries(self.arena, program);
        const making: Making = .{ .arena = self.arena, .io = self.io, .finished = finished, .libraries = libraries, .speed = speed };
        const wrong = try making.make(text) orelse return finished;
        try self.sayMistakeOfKaf(text, finished, wrong);
        return null;
    }

    /// Zig only refuses what kaf should not have written. Its first words are enough, and the line that led there.
    fn sayMistakeOfKaf(self: Command, text: []const u8, finished: []const u8, wrong: []const u8) !void {
        const file = try std.mem.concat(self.arena, u8, &.{ finished, ".zig" });
        if (lineIn(file, wrong)) |line| {
            if (lines.find(text, line)) |place| try self.out.print("{s}: ", .{place});
            try self.out.print("kaf made something of this that does not work. That is a mistake in kaf, not in your program\n    {s}:{d}\n", .{ file, line });
        } else try self.out.print("kaf could not make this. That is a mistake in kaf, not in your program\n", .{});

        const sign = "error: ";
        const from = std.mem.indexOf(u8, wrong, sign) orelse return self.out.print("{s}\n", .{wrong});
        var said = std.mem.splitScalar(u8, wrong[from + sign.len ..], '\n');
        try self.out.print("    {s}\n", .{said.first()});
    }

    /// The first line of this file that is spoken of.
    fn lineIn(file: []const u8, wrong: []const u8) ?usize {
        const from = std.mem.indexOf(u8, wrong, file) orelse return null;
        var numbers = std.mem.tokenizeScalar(u8, wrong[from + file.len ..], ':');
        return std.fmt.parseInt(usize, numbers.next() orelse return null, 10) catch null;
    }

    /// In `.made/`, next to what it is made from.
    fn placeFor(self: Command, path: []const u8) !Place {
        const is_file = std.mem.endsWith(u8, path, ".kf");
        const around = if (is_file) std.fs.path.dirname(path) orelse "." else path;
        const name = if (is_file) std.fs.path.stem(path) else std.fs.path.basename(try current().realPathFileAlloc(self.io, path, self.arena));
        return .{ .folder = try self.pathOf(&.{ around, ".made" }), .name = name };
    }

    fn pathOf(self: Command, parts: []const []const u8) ![]const u8 {
        return std.fs.path.join(self.arena, parts);
    }
};
