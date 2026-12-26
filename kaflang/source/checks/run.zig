//! Checks the language: what code means, and what is said about mistakes. `--write` writes down what is said now,
//! to be read before it is kept.
const std = @import("std");
const file = @import("../read/file.zig");
const format = @import("../format/format.zig").format;
const Reader = @import("../read/reader.zig").Reader;
const expressions = @import("../read/expressions.zig");
const show = @import("show.zig");
const Source = @import("../source.zig").Source;
const Mistakes = @import("../source.zig").Mistakes;
const Checker = @import("../check/checker.zig").Checker;
const Command = @import("../command.zig").Command;
const Tag = @import("../read/tokens.zig").Token.Tag;
const Modules = @import("../check/modules.zig").Modules;

const folder = "checks/";
/// The second folder is only for the checks.
const libraries = [_][]const u8{ "library", folder ++ "library" };

pub const Checks = struct {
    arena: std.mem.Allocator,
    io: std.Io,
    out: *std.Io.Writer,
    command: Command,
    write: bool,
    good: usize = 0,
    wrong: usize = 0,

    pub fn run(self: *Checks) !void {
        try self.checkMeanings();
        try self.checkSaid("refusals.txt", saidWhileReading);
        try self.checkSaid("programs.txt", saidWhileChecking);
        try self.checkResults();
        try self.checkFolders();
        try self.checkLibraries();
        try self.checkExamples();
        try self.checkColours();
        for (libraries ++ .{"examples"}) |path| try self.checkLook(path);
        try self.checkLook(folder ++ "folders");
        try self.out.print("{d} are as they should be, {d} are not\n", .{ self.good, self.wrong });
    }

    fn checkLibraries(self: *Checks) !void {
        for (libraries) |path| {
            var around = try std.Io.Dir.cwd().openDir(self.io, path, .{ .iterate = true });
            defer around.close(self.io);
            var each = around.iterate();
            while (try each.next(self.io)) |entry| try self.checkLibrary(path, try self.arena.dupe(u8, entry.name));
        }
    }

    fn checkLibrary(self: *Checks, path: []const u8, name: []const u8) !void {
        var mistakes: Mistakes = .{ .arena = self.arena };
        var modules: Modules = .{ .arena = self.arena, .io = self.io, .mistakes = &mistakes, .libraries = &libraries };
        const core = try modules.library("core", "library/core");
        const module = if (std.mem.eql(u8, name, "core")) core else try modules.library(name, try std.fs.path.join(self.arena, &.{ path, name }));

        var checker: Checker = .init(self.arena, &mistakes, core);
        try checker.check(module);
        try self.compare(name, "-- nothing was said", try listed(self.arena, &mistakes));
    }

    fn checkExamples(self: *Checks) !void {
        var around = try std.Io.Dir.cwd().openDir(self.io, "examples", .{ .iterate = true });
        defer around.close(self.io);
        var each = around.iterate();
        while (try each.next(self.io)) |entry| {
            if (!std.mem.endsWith(u8, entry.name, ".kf")) continue;
            const path = try std.fs.path.join(self.arena, &.{ "examples", entry.name });
            const source: Source = .{ .path = path, .text = try std.Io.Dir.cwd().readFileAlloc(self.io, path, self.arena, .unlimited) };
            var mistakes: Mistakes = .{ .arena = self.arena };
            try saidWhileChecking(self, &source, &mistakes);
            try self.compare(path, "-- nothing was said", try listed(self.arena, &mistakes));
        }
    }

    /// Editors have colours for every word of the language.
    fn checkColours(self: *Checks) !void {
        const colours = try std.Io.Dir.cwd().readFileAlloc(self.io, "editor/colours.json", self.arena, .unlimited);
        var written = std.mem.tokenizeAny(u8, colours, "|()\\\" ");
        var known: std.StringHashMapUnmanaged(void) = .empty;
        while (written.next()) |word| try known.put(self.arena, word, {});

        for (std.enums.values(Tag)) |tag| if (tag.isWord()) {
            const name = @tagName(tag);
            try self.compare(name, "in editor/colours.json", if (known.contains(name)) "in editor/colours.json" else "missing there");
        };
    }

    /// Our own files look the way that `kaf format` writes them.
    fn checkLook(self: *Checks, path: []const u8) !void {
        var around = try std.Io.Dir.cwd().openDir(self.io, path, .{ .iterate = true });
        defer around.close(self.io);
        var walker = try around.walk(self.arena);
        while (try walker.next(self.io)) |entry| {
            if (!std.mem.endsWith(u8, entry.basename, ".kf")) continue;
            const text = try entry.dir.readFileAlloc(self.io, entry.basename, self.arena, .unlimited);
            try self.compare(entry.path, text, try self.formatted(text) orelse continue);
        }
    }

    /// Whatever a program looks like, only spaces and commas change, and nothing is left to do the second time.
    fn checkFormat(self: *Checks, name: []const u8, text: []const u8) !void {
        const once = try self.formatted(text) orelse return;
        const twice = try self.formatted(once) orelse "nothing that can be read";
        try self.compare(name, once, twice);
        try self.compare(name, try self.withoutSpaces(text), try self.withoutSpaces(once));
    }

    fn formatted(self: *Checks, text: []const u8) !?[]const u8 {
        var mistakes: Mistakes = .{ .arena = self.arena };
        return format(self.arena, &.{ .path = "", .text = text }, &mistakes);
    }

    fn withoutSpaces(self: *Checks, text: []const u8) ![]const u8 {
        var kept: std.ArrayList(u8) = .empty;
        for (text) |byte| if (std.mem.indexOfScalar(u8, " \n,", byte) == null) try kept.append(self.arena, byte);
        return kept.items;
    }

    fn load(self: *Checks, comptime name: []const u8) ![]const u8 {
        return std.Io.Dir.cwd().readFileAlloc(self.io, folder ++ name, self.arena, .unlimited);
    }

    fn compare(self: *Checks, code: []const u8, wanted: []const u8, got: []const u8) !void {
        if (std.mem.eql(u8, wanted, got)) {
            self.good += 1;
            return;
        }
        self.wrong += 1;
        try self.out.print("{s}\n  wanted  {s}\n  got     {s}\n\n", .{ code, wanted, got });
    }

    /// Code, and under it, further in, how it is understood.
    fn checkMeanings(self: *Checks) !void {
        var parts = std.mem.tokenizeSequence(u8, try self.load("meanings.txt"), "\n\n");
        // The first part explains the file.
        _ = parts.next();

        while (parts.next()) |part| {
            const code_end = std.mem.lastIndexOfScalar(u8, std.mem.trimEnd(u8, part, "\n"), '\n').?;
            const code = std.mem.trim(u8, part[0..code_end], "\n");
            const wanted = std.mem.trim(u8, part[code_end..], " \n");
            try self.compare(code, wanted, try meaningOf(self.arena, code));
        }
    }

    /// `== name`, the code, and `-- ` before what must be said about it.
    fn checkResults(self: *Checks) !void {
        var parts = std.mem.splitSequence(u8, try self.load("results.txt"), "\n== ");
        var new: std.Io.Writer.Allocating = .init(self.arena);
        try new.writer.writeAll(parts.first());

        // Making them takes the longest, so all are made at the same time.
        const Waiting = struct { part: Part, result: std.Io.Future(anyerror![]const u8) };
        var waiting: std.ArrayList(Waiting) = .empty;
        while (parts.next()) |text| {
            const part: Part = .of(text);
            const number = waiting.items.len;
            try waiting.append(self.arena, .{ .part = part, .result = self.io.async(resultOf, .{ self, part.code, number }) });
        }

        for (waiting.items) |*each| {
            const part = each.part;
            try self.checkFormat(part.name, part.code);
            const got = try each.result.await(self.io);
            try new.writer.print("\n== {s}\n{s}\n{s}\n", .{ part.name, part.code, got });
            if (!self.write) try self.compare(part.name, part.wanted, got);
        }
        if (self.write) try std.Io.Dir.cwd().writeFile(self.io, .{ .sub_path = folder ++ "results.txt", .data = new.written() });
    }

    /// Every line that was printed, with a mark before it.
    fn resultOf(self: *const Checks, text: []const u8, number: usize) anyerror![]const u8 {
        const source = try self.arena.create(Source);
        source.* = .{ .path = "program.kf", .text = text };
        return self.printedBy(.{ .source = source }, try std.fmt.allocPrint(self.arena, "check-{d}", .{number}));
    }

    /// Programs of several folders. What they print, or what is said about them, stands beside them.
    fn checkFolders(self: *Checks) !void {
        var around = try std.Io.Dir.cwd().openDir(self.io, folder ++ "folders", .{ .iterate = true });
        defer around.close(self.io);
        var each = around.iterate();
        while (try each.next(self.io)) |entry| {
            const path = try std.fs.path.join(self.arena, &.{ folder ++ "folders", entry.name });
            const expected = try std.mem.concat(self.arena, u8, &.{ path, "/expected.txt" });
            const got = try std.mem.concat(self.arena, u8, &.{ try self.printedBy(.{ .path = path }, try self.arena.dupe(u8, entry.name)), "\n" });

            if (self.write) {
                try std.Io.Dir.cwd().writeFile(self.io, .{ .sub_path = expected, .data = got });
            } else try self.compare(path, try std.Io.Dir.cwd().readFileAlloc(self.io, expected, self.arena, .unlimited), got);
        }
    }

    /// Each line with a mark before it.
    fn printedBy(self: *const Checks, written: Command.Written, name: []const u8) ![]const u8 {
        var command = self.command;
        command.libraries = libraries[1..];
        const printed = try command.printedBy(written, name);

        var marked: std.Io.Writer.Allocating = .init(self.arena);
        var lines = std.mem.splitScalar(u8, std.mem.trimEnd(u8, printed, "\n"), '\n');
        while (lines.next()) |line| {
            if (marked.written().len > 0) try marked.writer.writeByte('\n');
            try marked.writer.print("-- {s}", .{line});
        }
        return marked.written();
    }

    fn checkSaid(self: *Checks, comptime name_of_file: []const u8, saidAbout: fn (*Checks, *const Source, *Mistakes) anyerror!void) !void {
        var parts = std.mem.splitSequence(u8, try self.load(name_of_file), "\n== ");
        var new: std.Io.Writer.Allocating = .init(self.arena);
        try new.writer.writeAll(parts.first());

        while (parts.next()) |text| {
            const part: Part = .of(text);
            try self.checkFormat(part.name, part.code);
            const source: Source = .{ .path = "", .text = part.code };
            var mistakes: Mistakes = .{ .arena = self.arena };
            try saidAbout(self, &source, &mistakes);
            const got = try listed(self.arena, &mistakes);
            try new.writer.print("\n== {s}\n{s}\n{s}\n", .{ part.name, part.code, got });
            if (!self.write) try self.compare(part.name, part.wanted, got);
        }

        if (self.write) try std.Io.Dir.cwd().writeFile(self.io, .{ .sub_path = folder ++ name_of_file, .data = new.written() });
    }
};

/// `== name`, the code, and `-- ` before each line that is expected of it.
const Part = struct {
    name: []const u8,
    code: []const u8,
    wanted: []const u8,

    fn of(text: []const u8) Part {
        const name_end = std.mem.indexOfScalar(u8, text, '\n').?;
        const code_end = std.mem.indexOf(u8, text, "\n-- ") orelse text.len;
        return .{
            .name = text[0..name_end],
            .code = std.mem.trimEnd(u8, text[name_end + 1 .. code_end], "\n"),
            .wanted = std.mem.trim(u8, text[code_end..], "\n"),
        };
    }
};

/// The code with every bracket, or why it is refused.
fn meaningOf(arena: std.mem.Allocator, code: []const u8) ![]const u8 {
    const source: Source = .{ .path = "", .text = code };
    var mistakes: Mistakes = .{ .arena = arena };
    var meaning: std.Io.Writer.Allocating = .init(arena);
    understand(arena, &source, &mistakes, &meaning.writer) catch |failure| switch (failure) {
        error.Mistake => try meaning.writer.print("refused: {s}", .{mistakes.list.items[0].what}),
        else => return failure,
    };
    return meaning.written();
}

fn understand(arena: std.mem.Allocator, source: *const Source, mistakes: *Mistakes, out: *std.Io.Writer) !void {
    var reader = try Reader.init(arena, source, .{ .from = 0, .to = @intCast(source.text.len) }, mistakes);
    const value = try expressions.expression(&reader);
    if (!reader.at(.end)) return reader.fail("wanted nothing more");
    try show.expression(out, value);
}

fn saidWhileReading(self: *Checks, source: *const Source, mistakes: *Mistakes) !void {
    _ = try file.read(self.arena, source, mistakes);
}

fn saidWhileChecking(self: *Checks, source: *const Source, mistakes: *Mistakes) !void {
    var modules: Modules = .{ .arena = self.arena, .io = self.io, .mistakes = mistakes, .libraries = &libraries };
    const core = try modules.library("core", "library/core");
    const module = try modules.text(source);
    if (mistakes.list.items.len > 0) return;

    var checker: Checker = .init(self.arena, mistakes, core);
    try checker.check(module);
    // A note never stands beside a mistake, so what is listed here is one or the other.
    try mistakes.list.appendSlice(self.arena, checker.program.notes);
}

/// Each mistake on a line of its own.
fn listed(arena: std.mem.Allocator, mistakes: *const Mistakes) ![]const u8 {
    if (mistakes.list.items.len == 0) return "-- nothing was said";

    var said: std.Io.Writer.Allocating = .init(arena);
    for (mistakes.list.items, 0..) |mistake, i| {
        const line, const column = mistake.source.lineAndColumn(mistake.where.from);
        if (i > 0) try said.writer.writeByte('\n');
        try said.writer.print("-- {d}:{d} {s}", .{ line, column, mistake.what });
    }
    return said.written();
}
