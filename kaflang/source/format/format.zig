//! Writes a file the way every file of kaflang looks. Where a line ends is up to whoever wrote it, and so are single empty lines.
//! Spaces, indentation, and the comma after the last one are not.
const std = @import("std");
const file = @import("../read/file.zig");
const spaces = @import("spaces.zig");
const Mistakes = @import("../source.zig").Mistakes;
const Reader = @import("../read/reader.zig").Reader;
const Source = @import("../source.zig").Source;
const Token = @import("../read/tokens.zig").Token;

const Error = std.Io.Writer.Error || error{OutOfMemory};
const step = 4;

/// Nothing when there are mistakes in it, which are added to `mistakes`.
pub fn format(arena: std.mem.Allocator, source: *const Source, mistakes: *Mistakes) error{OutOfMemory}!?[]const u8 {
    var reader = Reader.ofAll(arena, source, mistakes) catch |failure| switch (failure) {
        error.Mistake => return null,
        error.OutOfMemory => return error.OutOfMemory,
    };
    const count = mistakes.list.items.len;
    _ = try file.readWith(&reader);
    if (mistakes.list.items.len > count) return null;

    var out: std.Io.Writer.Allocating = .init(arena);
    var formatter: Formatter = .{
        .arena = arena,
        .source = source,
        .tokens = reader.tokens,
        .partners = try partnersOf(arena, reader.tokens),
        .out = &out.writer,
    };
    formatter.run() catch return error.OutOfMemory;
    return out.written();
}

/// For each bracket the place of the one that belongs to it.
fn partnersOf(arena: std.mem.Allocator, tokens: []const Token) error{OutOfMemory}![]const usize {
    const partners = try arena.alloc(usize, tokens.len);
    var open: std.ArrayList(usize) = .empty;
    for (tokens, 0..) |token, i| {
        if (spaces.opens(token)) try open.append(arena, i);
        if (!spaces.closes(token)) continue;

        const begin = open.pop().?;
        partners[begin] = i;
        partners[i] = begin;
    }
    return partners;
}

const Formatter = struct {
    arena: std.mem.Allocator,
    source: *const Source,
    tokens: []const Token,
    partners: []const usize,
    out: *std.Io.Writer,
    /// All that are open.
    brackets: std.ArrayList(Bracket) = .empty,
    /// Every `if` and the like whose `{` is still to come.
    heads: std.ArrayList(Head) = .empty,
    /// How far in the line begins that is being written.
    indent: usize = 0,
    has_line: bool = false,

    const Bracket = struct { line_indent: usize, has_commas: bool = false };
    const Head = struct { line_indent: usize, depth: usize };

    fn run(self: *Formatter) Error!void {
        for (self.tokens, 0..) |token, i| {
            if (self.isLostComma(i)) continue;
            if (self.beginsLine(i)) {
                try self.newLine(i);
            } else if (spaces.between(self.before(i), token)) {
                try self.out.writeByte(' ');
            }
            try self.write(token);
            try self.remember(token);
        }
    }

    fn remember(self: *Formatter, token: Token) error{OutOfMemory}!void {
        const has_head = token.role == .word or token.tag == .@"if" or token.tag == .@"while" or token.tag == .@"for";
        if (has_head) try self.heads.append(self.arena, .{ .line_indent = self.indent, .depth = self.brackets.items.len });
        if (spaces.opens(token)) try self.brackets.append(self.arena, .{ .line_indent = self.indentOf(token) });
        if (spaces.closes(token)) _ = self.brackets.pop();

        const is_in_list = token.tag == .@"," and self.brackets.items.len > 0;
        if (is_in_list) self.brackets.items[self.brackets.items.len - 1].has_commas = true;
    }

    /// What is inside of a bracket is further in than the line that it is on, but a long condition has several.
    fn indentOf(self: *Formatter, bracket: Token) usize {
        const head = self.heads.getLastOrNull() orelse return self.indent;
        if (bracket.tag != .@"{" or head.depth != self.brackets.items.len) return self.indent;
        _ = self.heads.pop();
        return head.line_indent;
    }

    fn before(self: *const Formatter, i: usize) Token {
        return self.tokens[if (self.isLostComma(i - 1)) i - 2 else i - 1];
    }

    /// `(a, b,)` on one line.
    fn isLostComma(self: *const Formatter, i: usize) bool {
        if (self.tokens[i].tag != .@",") return false;
        return spaces.closes(self.tokens[i + 1]) and !self.beginsLine(i + 1);
    }

    fn beginsLine(self: *const Formatter, i: usize) bool {
        const token = self.tokens[i];
        if (i == 0 or token.tag == .end or self.hasComment(i)) return true;
        if (token.tag == .@"}") return self.isTall(self.partners[i]);
        if (spaces.closes(token)) {
            const first = self.partners[i] + 1;
            return first < i and self.beginsLine(first);
        }
        if (self.tokens[i - 1].tag == .@"{") return self.isTall(i - 1);

        const follows_block = token.tag == .@"else" and self.tokens[i - 1].tag == .@"}" and self.tokens[i + 1].tag != .@"=>";
        return token.first and !follows_block;
    }

    /// Whether what is in these braces has lines of its own.
    fn isTall(self: *const Formatter, open: usize) bool {
        for (self.tokens[open + 1 .. self.partners[open] + 1]) |token| if (token.first) return true;
        return false;
    }

    fn hasComment(self: *const Formatter, i: usize) bool {
        return std.mem.indexOf(u8, self.gapBefore(i), "//") != null;
    }

    /// Spaces, empty lines and comments.
    fn gapBefore(self: *const Formatter, i: usize) []const u8 {
        const from = if (i == 0) 0 else self.tokens[i - 1].span.to;
        return self.source.text[from..self.tokens[i].span.from];
    }

    fn newLine(self: *Formatter, i: usize) Error!void {
        const token = self.tokens[i];
        const closes = spaces.closes(token);
        const inside = if (self.last()) |bracket| bracket.line_indent + step else 0;
        const indent = if (closes) self.last().?.line_indent else if (self.goesOn(i)) inside + step else inside;

        const wants_comma = closes and self.last().?.has_commas and self.tokens[i - 1].tag != .@"," and token.tag != .@"}";
        if (wants_comma) try self.out.writeByte(',');

        const follows_empty = try self.comments(i, if (closes) inside else indent);
        if (token.tag == .end) return if (self.has_line) self.out.writeByte('\n');
        try self.begin(indent, follows_empty and !closes);
        self.indent = indent;
    }

    /// Those between this and what was before it. Says whether an empty line comes after them.
    fn comments(self: *Formatter, i: usize, indent: usize) Error!bool {
        var may_be_empty = i > 0 and !spaces.opens(self.tokens[i - 1]);
        var follows_empty = false;
        var is_beside = i > 0;
        var lines = std.mem.splitScalar(u8, self.gapBefore(i), '\n');
        while (lines.next()) |line| : (is_beside = false) {
            const comment = std.mem.trim(u8, line, " \r");
            if (comment.len == 0) {
                const is_whole_line = !is_beside and lines.peek() != null;
                if (is_whole_line) follows_empty = may_be_empty;
                continue;
            }
            if (is_beside) try self.out.writeByte(' ') else try self.begin(indent, follows_empty);
            try self.out.writeAll(comment);
            may_be_empty = true;
            follows_empty = false;
        }
        return follows_empty;
    }

    /// Ends the line that was written so far, and begins another.
    fn begin(self: *Formatter, indent: usize, follows_empty: bool) Error!void {
        if (self.has_line) try self.out.writeByte('\n');
        if (follows_empty) try self.out.writeByte('\n');
        try self.out.splatByteAll(' ', indent);
        self.has_line = true;
    }

    fn last(self: *const Formatter) ?Bracket {
        return self.brackets.getLastOrNull();
    }

    /// The line before this one had not come to its end.
    fn goesOn(self: *const Formatter, i: usize) bool {
        if (i == 0) return false;
        const left = self.tokens[i - 1];
        const right = self.tokens[i];
        const hangs = right.tag == .@"?." or (right.tag == .@"." and !spaces.opens(left) and left.tag != .@",");
        return hangs or spaces.standsApart(left) or spaces.standsApart(right);
    }

    fn write(self: *Formatter, token: Token) Error!void {
        const text = self.source.cut(token.span);
        if (token.tag != .long_text) return self.out.writeAll(text);

        // Its lines are as far in as the quotes that close it, so they move together with them.
        const quotes_at = std.mem.lastIndexOfScalar(u8, text, '\n').? + 1;
        const edge = text.len - quotes_at - "\"\"\"".len;
        var lines = std.mem.splitScalar(u8, text, '\n');
        try self.out.writeAll(lines.first());
        while (lines.next()) |line| {
            try self.out.writeByte('\n');
            const inside = line[@min(edge, line.len)..];
            if (inside.len == 0) continue;
            try self.out.splatByteAll(' ', self.indent + step);
            try self.out.writeAll(inside);
        }
    }
};
