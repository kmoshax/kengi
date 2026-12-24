//! What `kaf` does with a program: understands it, writes it as Zig, and lets Zig make it.
const std = @import("std");
const Checker = @import("check/checker.zig").Checker;
const Mistakes = @import("source.zig").Mistakes;
const Module = @import("check/modules.zig").Module;
const Modules = @import("check/modules.zig").Modules;
const Program = @import("check/program.zig").Program;
const Source = @import("source.zig").Source;
const zig = @import("write/zig.zig");

const current = std.Io.Dir.cwd;

pub const Command = struct {
    arena: std.mem.Allocator,
    io: std.Io,
    out: *std.Io.Writer,
    /// The folder of kaflang.
    home: []const u8,

    pub const Name = enum { run, build, check, self };

    /// A file or a folder, or text that is in no file.
    const Written = union(enum) { path: []const u8, source: *const Source };

    /// Where the Zig file and the finished program go, and what they are called.
    const Place = struct { folder: []const u8, name: []const u8 };

    /// `safe` takes longer to make and runs faster. Both stop at what is broken.
    const Speed = enum { debug, safe };

    pub fn check(self: Command, paths: []const [:0]const u8) !u8 {
        var is_good = true;
        for (paths) |path| {
            if (try self.understand(.{ .path = path }) == null) is_good = false;
        }
        if (is_good) try self.out.print("ok\n", .{});
        return if (is_good) 0 else 1;
    }

    pub fn run(self: Command, path: []const u8, arguments: []const [:0]const u8) !u8 {
        const finished = try self.make(.{ .path = path }, try self.placeFor(path), .debug) orelse return 1;
        try self.out.flush();

        const words = try std.mem.concat(self.arena, []const u8, &.{ &.{finished}, arguments });
        var child = try std.process.spawn(self.io, .{ .argv = words });
        return switch (try child.wait(self.io)) {
            .exited => |status| status,
            else => 1,
        };
    }

    pub fn build(self: Command, path: []const u8) !u8 {
        const finished = try self.make(.{ .path = path }, try self.placeFor(path), .safe) orelse return 1;
        try self.out.print("{s}\n", .{finished});
        return 0;
    }

    /// Everything that a program prints, or what is wrong with it.
    pub fn printedBy(self: Command, source: *const Source, name: []const u8) ![]const u8 {
        var said: std.Io.Writer.Allocating = .init(self.arena);
        var quiet = self;
        quiet.out = &said.writer;
        const place: Place = .{ .folder = try self.pathOf(&.{ self.home, ".made" }), .name = name };
        const finished = try quiet.make(.{ .source = source }, place, .debug) orelse return said.written();

        const result = try std.process.run(self.arena, self.io, .{ .argv = &.{finished} });
        return std.mem.concat(self.arena, u8, &.{ result.stdout, result.stderr });
    }

    /// Nothing when there are mistakes, which are said then.
    fn understand(self: Command, written: Written) !?*const Program {
        var mistakes: Mistakes = .{ .arena = self.arena };
        const library = try self.pathOf(&.{ self.home, "library" });
        const libraries = try self.arena.dupe([]const u8, &.{library});
        var modules: Modules = .{ .arena = self.arena, .io = self.io, .mistakes = &mistakes, .libraries = libraries };
        const core = try modules.load("core", try self.pathOf(&.{ library, "core" }));
        const main = switch (written) {
            .path => |path| try modules.load("main", path),
            .source => |source| try modules.of("main", &.{source}),
        };

        const checker = try self.arena.create(Checker);
        checker.* = .init(self.arena, &mistakes, core);
        const is_read = mistakes.list.items.len == 0;
        if (is_read) try checker.check(main);

        for (mistakes.list.items) |mistake| try self.out.print("{f}", .{mistake});
        return if (mistakes.list.items.len == 0) &checker.program else null;
    }

    /// Gives the finished program.
    fn make(self: Command, written: Written, place: Place, speed: Speed) !?[]const u8 {
        const program = try self.understand(written) orelse return null;
        if (program.main == null) {
            try self.out.print("there is no fn main( ) to begin with\n", .{});
            return null;
        }

        const finished = try self.pathOf(&.{ place.folder, place.name });
        const source = try std.mem.concat(self.arena, u8, &.{ finished, ".zig" });
        var text: std.Io.Writer.Allocating = .init(self.arena);
        try zig.write(self.arena, program, &text.writer);
        try current().createDirPath(self.io, place.folder);
        try current().writeFile(self.io, .{ .sub_path = source, .data = text.written() });

        const is_made = try self.compile(program, source, finished, speed);
        return if (is_made) finished else null;
    }

    fn compile(self: Command, program: *const Program, source: []const u8, finished: []const u8, speed: Speed) !bool {
        var words: std.ArrayList([]const u8) = .empty;
        const libraries = try zig.libraries(self.arena, program);
        const mode = try std.fmt.allocPrint(self.arena, "-O{t}", .{speed});
        const target = try std.fmt.allocPrint(self.arena, "-femit-bin={s}", .{finished});
        try words.appendSlice(self.arena, &.{ "zig", "build-exe", mode, target });
        for (libraries) |module| try words.appendSlice(self.arena, &.{ "--dep", module.name });
        try words.append(self.arena, try std.fmt.allocPrint(self.arena, "-Mmain={s}", .{source}));
        for (libraries) |module| try self.addLibrary(&words, module);

        const result = try std.process.run(self.arena, self.io, .{ .argv = words.items });
        if (result.term == .exited and result.term.exited == 0) return true;
        try self.out.print("This is a mistake in kaf itself, not in your program:\n{s}\n", .{result.stderr});
        return false;
    }

    /// Its Zig file has the name of its folder, and may use the core library.
    fn addLibrary(self: Command, words: *std.ArrayList([]const u8), module: *const Module) !void {
        const is_core = std.mem.eql(u8, module.name, "core");
        if (!is_core) try words.appendSlice(self.arena, &.{ "--dep", "core" });
        const file = try std.fmt.allocPrint(self.arena, "-M{s}={s}/{s}.zig", .{ module.name, module.path, module.name });
        try words.append(self.arena, file);
    }

    /// In `.made/`, next to what it is made from.
    fn placeFor(self: Command, path: []const u8) !Place {
        const is_file = std.mem.endsWith(u8, path, ".kf");
        const around = if (is_file) std.fs.path.dirname(path) orelse "." else path;
        const named_after = if (is_file) path else try std.fs.path.resolve(self.arena, &.{path});
        return .{ .folder = try self.pathOf(&.{ around, ".made" }), .name = std.fs.path.stem(named_after) };
    }

    fn pathOf(self: Command, parts: []const []const u8) ![]const u8 {
        return std.fs.path.join(self.arena, parts);
    }
};
