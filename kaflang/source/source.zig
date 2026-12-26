//! The text of one file, and what is wrong with it.
const std = @import("std");

/// Counted in bytes from the beginning of the file.
pub const Place = u32;
pub const Span = struct { from: Place, to: Place };

pub const Source = struct {
    path: []const u8,
    text: []const u8,

    pub fn cut(self: *const Source, span: Span) []const u8 {
        return self.text[span.from..span.to];
    }

    /// Both begin at 1, as editors count them.
    pub fn lineAndColumn(self: *const Source, at: Place) struct { usize, usize } {
        const lines_before = std.mem.count(u8, self.text[0..at], "\n");
        return .{ lines_before + 1, at - self.lineStart(at) + 1 };
    }

    fn lineAround(self: *const Source, at: Place) []const u8 {
        const end = std.mem.indexOfScalarPos(u8, self.text, at, '\n') orelse self.text.len;
        return self.text[self.lineStart(at)..end];
    }

    fn lineStart(self: *const Source, at: Place) usize {
        const line_end = std.mem.lastIndexOfScalar(u8, self.text[0..at], '\n') orelse return 0;
        return line_end + 1;
    }
};

pub const Mistake = struct {
    source: *const Source,
    where: Span,
    what: []const u8,

    /// The place, what is wrong, and the line with a mark under it.
    pub fn format(self: Mistake, out: *std.Io.Writer) std.Io.Writer.Error!void {
        const line, const column = self.source.lineAndColumn(self.where.from);
        const text = self.source.lineAround(self.where.from);
        try out.print("{s}:{d}:{d}: {s}\n    {s}\n    ", .{ self.source.path, line, column, self.what, text });

        // Tabs stay tabs, so that the mark stands under the right letter.
        for (text[0..@min(column - 1, text.len)]) |letter| try out.writeByte(if (letter == '\t') '\t' else ' ');
        const left_on_line = text.len -| (column - 1);
        try out.splatByteAll('^', @max(1, @min(self.where.to - self.where.from, left_on_line)));
        try out.writeByte('\n');
    }
};

/// Every mistake that was found, in all files.
pub const Mistakes = struct {
    arena: std.mem.Allocator,
    list: std.ArrayList(Mistake) = .empty,

    pub const Error = error{ Mistake, OutOfMemory };

    pub fn add(self: *Mistakes, source: *const Source, where: Span, comptime what: []const u8, args: anytype) error{OutOfMemory}!void {
        // Whatever else is wrong at the same place comes from the first one, or shows once that is right.
        for (self.list.items) |known| if (known.source == source and known.where.from == where.from) return;
        const text = try std.fmt.allocPrint(self.arena, what, args);
        try self.list.append(self.arena, .{ .source = source, .where = where, .what = text });
    }

    /// The way somebody reads who goes through the files.
    pub fn sort(self: *Mistakes) void {
        std.mem.sort(Mistake, self.list.items, {}, comesFirst);
    }

    fn comesFirst(_: void, one: Mistake, other: Mistake) bool {
        const order = std.mem.order(u8, one.source.path, other.source.path);
        return if (order == .eq) one.where.from < other.where.from else order == .lt;
    }

    pub fn fail(self: *Mistakes, source: *const Source, where: Span, comptime what: []const u8, args: anytype) Error {
        try self.add(source, where, what, args);
        return error.Mistake;
    }
};
