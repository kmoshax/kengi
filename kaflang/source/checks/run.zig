//! Checks the language: what code means, and what is said about mistakes. `--write` writes down what is said now,
//! to be read before it is kept.
const std = @import("std");
const file = @import("../read/file.zig");
const Reader = @import("../read/reader.zig").Reader;
const expressions = @import("../read/expressions.zig");
const show = @import("show.zig");
const Source = @import("../source.zig").Source;
const Mistakes = @import("../source.zig").Mistakes;

const folder = "checks/";

pub const Checks = struct {
    arena: std.mem.Allocator,
    io: std.Io,
    out: *std.Io.Writer,
    write: bool,
    good: usize = 0,
    wrong: usize = 0,

    pub fn run(self: *Checks) !void {
        try self.checkMeanings();
        try self.checkRefusals();
        try self.out.print("{d} are as they should be, {d} are not\n", .{ self.good, self.wrong });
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
    fn checkRefusals(self: *Checks) !void {
        var parts = std.mem.splitSequence(u8, try self.load("refusals.txt"), "\n== ");
        var new: std.Io.Writer.Allocating = .init(self.arena);
        try new.writer.writeAll(parts.first());

        while (parts.next()) |part| {
            const name_end = std.mem.indexOfScalar(u8, part, '\n').?;
            const code_end = std.mem.indexOf(u8, part, "\n-- ") orelse part.len;
            const name = part[0..name_end];
            const code = std.mem.trimEnd(u8, part[name_end + 1 .. code_end], "\n");
            const wanted = std.mem.trim(u8, part[code_end..], "\n");

            const got = try saidAbout(self.arena, code);
            try new.writer.print("\n== {s}\n{s}\n{s}\n", .{ name, code, got });
            if (!self.write) try self.compare(name, wanted, got);
        }

        if (self.write) try std.Io.Dir.cwd().writeFile(self.io, .{ .sub_path = folder ++ "refusals.txt", .data = new.written() });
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

/// Every mistake in the code, each on a line of its own.
fn saidAbout(arena: std.mem.Allocator, code: []const u8) ![]const u8 {
    const source: Source = .{ .path = "", .text = code };
    var mistakes: Mistakes = .{ .arena = arena };
    _ = try file.read(arena, &source, &mistakes);
    if (mistakes.list.items.len == 0) return "-- nothing was said";

    var said: std.Io.Writer.Allocating = .init(arena);
    for (mistakes.list.items, 0..) |mistake, i| {
        const line, const column = source.lineAndColumn(mistake.where.from);
        if (i > 0) try said.writer.writeByte('\n');
        try said.writer.print("-- {d}:{d} {s}", .{ line, column, mistake.what });
    }
    return said.written();
}
