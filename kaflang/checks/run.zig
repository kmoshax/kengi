//! Checks the language: what code means, and what is said about mistakes. `--write` writes down what is said now,
//! to be read before it is kept.
const std = @import("std");
const source_ = @import("../source.zig");
const reader = @import("../read/reader.zig");
const expressions = @import("../read/expressions.zig");
const show = @import("show.zig");
const Source = source_.Source;
const Mistakes = source_.Mistakes;

const folder = "kaflang/checks/";

pub const Checks = struct {
    arena: std.mem.Allocator,
    io: std.Io,
    out: *std.Io.Writer,
    write: bool,
    good: usize = 0,
    wrong: usize = 0,

    pub fn run(c: *Checks) !void {
        try c.meanings();
        try c.refusals();
        try c.out.print("{d} are as they should be, {d} are not\n", .{ c.good, c.wrong });
    }

    fn load(c: *Checks, name: []const u8) ![]const u8 {
        return std.Io.Dir.cwd().readFileAlloc(c.io, try std.fmt.allocPrint(c.arena, folder ++ "{s}", .{name}), c.arena, .unlimited);
    }
    fn compare(c: *Checks, code: []const u8, wanted: []const u8, got: []const u8) !void {
        if (std.mem.eql(u8, wanted, got)) {
            c.good += 1;
            return;
        }
        c.wrong += 1;
        try c.out.print("{s}\n  wanted  {s}\n  got     {s}\n\n", .{ code, wanted, got });
    }

    /// Code, and under it, further in, how it is understood.
    fn meanings(c: *Checks) !void {
        var parts = std.mem.tokenizeSequence(u8, try c.load("meanings.txt"), "\n\n");
        _ = parts.next();
        while (parts.next()) |part| {
            const last = std.mem.lastIndexOfScalar(u8, std.mem.trimEnd(u8, part, "\n"), '\n').?;
            const code = std.mem.trim(u8, part[0..last], "\n");
            var mistakes: Mistakes = .{ .arena = c.arena };
            var got: std.Io.Writer.Allocating = .init(c.arena);
            const source: Source = .{ .path = "", .text = code };
            understand(c.arena, &source, &mistakes, &got.writer) catch |e| switch (e) {
                error.Mistake => try got.writer.print("refused: {s}", .{mistakes.list.items[0].what}),
                else => return e,
            };
            try c.compare(code, std.mem.trim(u8, part[last..], " \n"), got.written());
        }
    }
    fn understand(arena: std.mem.Allocator, source: *const Source, mistakes: *Mistakes, w: *std.Io.Writer) !void {
        var r = try reader.Reader.init(arena, source, .{ .from = 0, .to = @intCast(source.text.len) }, mistakes);
        const e = try expressions.expression(&r);
        if (!r.at(.end)) return r.fail("wanted nothing more");
        try show.expr(w, e);
    }

    /// `== name`, the code, and `-- ` before what must be said about it.
    fn refusals(c: *Checks) !void {
        const text = try c.load("refusals.txt");
        var parts = std.mem.splitSequence(u8, text, "\n== ");
        var new: std.Io.Writer.Allocating = .init(c.arena);
        try new.writer.writeAll(parts.first());
        while (parts.next()) |part| {
            const line = std.mem.indexOfScalar(u8, part, '\n').?;
            const end = std.mem.indexOf(u8, part, "\n-- ") orelse part.len;
            const code = std.mem.trimEnd(u8, part[line + 1 .. end], "\n");
            const wanted = std.mem.trim(u8, part[end..], "\n");
            const source: Source = .{ .path = "", .text = code };
            var mistakes: Mistakes = .{ .arena = c.arena };
            _ = try reader.read(c.arena, &source, &mistakes);
            var got: std.Io.Writer.Allocating = .init(c.arena);
            for (mistakes.list.items, 0..) |m, i| {
                const at = source.lineAndColumn(m.where.from);
                try got.writer.print("{s}-- {d}:{d} {s}", .{ if (i > 0) "\n" else "", at[0], at[1], m.what });
            }
            if (mistakes.list.items.len == 0) try got.writer.writeAll("-- nothing was said");
            try new.writer.print("\n== {s}\n{s}\n{s}\n", .{ part[0..line], code, got.written() });
            if (!c.write) try c.compare(part[0..line], wanted, got.written());
        }
        if (c.write) try std.Io.Dir.cwd().writeFile(c.io, .{ .sub_path = folder ++ "refusals.txt", .data = new.written() });
    }
};
