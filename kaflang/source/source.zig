//! The text of one file, and what is wrong with it.
const std = @import("std");

/// Counted in bytes from the beginning of the file.
pub const Place = u32;
pub const Span = struct { from: Place, to: Place };

pub const Source = struct {
    path: []const u8,
    text: []const u8,

    pub fn cut(s: *const Source, span: Span) []const u8 {
        return s.text[span.from..span.to];
    }

    /// Both begin at 1, as editors count them.
    pub fn lineAndColumn(s: *const Source, at: Place) struct { usize, usize } {
        const before = s.text[0..at];
        const start = if (std.mem.lastIndexOfScalar(u8, before, '\n')) |i| i + 1 else 0;
        return .{ std.mem.count(u8, before, "\n") + 1, at - start + 1 };
    }

    fn lineAround(s: *const Source, at: Place) []const u8 {
        const start = if (std.mem.lastIndexOfScalar(u8, s.text[0..at], '\n')) |i| i + 1 else 0;
        const end = std.mem.indexOfScalarPos(u8, s.text, at, '\n') orelse s.text.len;
        return s.text[start..end];
    }
};

pub const Mistake = struct {
    source: *const Source,
    where: Span,
    what: []const u8,

    /// The place, what is wrong, and the line with a mark under it.
    pub fn format(m: Mistake, w: *std.Io.Writer) std.Io.Writer.Error!void {
        const line, const column = m.source.lineAndColumn(m.where.from);
        const text = m.source.lineAround(m.where.from);
        try w.print("{s}:{d}:{d}: {s}\n    {s}\n    ", .{ m.source.path, line, column, m.what, text });
        for (text[0..@min(column - 1, text.len)]) |c| try w.writeByte(if (c == '\t') '\t' else ' ');
        const left = text.len -| (column - 1);
        try w.splatByteAll('^', @max(1, @min(m.where.to - m.where.from, left)));
        try w.writeByte('\n');
    }
};

/// Every mistake that was found, in all files.
pub const Mistakes = struct {
    arena: std.mem.Allocator,
    list: std.ArrayList(Mistake) = .empty,

    pub const Error = error{ Mistake, OutOfMemory };

    pub fn add(m: *Mistakes, source: *const Source, where: Span, comptime what: []const u8, args: anytype) error{OutOfMemory}!void {
        try m.list.append(m.arena, .{ .source = source, .where = where, .what = try std.fmt.allocPrint(m.arena, what, args) });
    }

    pub fn fail(m: *Mistakes, source: *const Source, where: Span, comptime what: []const u8, args: anytype) Error {
        try m.add(source, where, what, args);
        return error.Mistake;
    }
};
