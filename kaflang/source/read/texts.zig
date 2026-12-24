//! Reads what stands between quotes: signs written with `\`, and code in `{ }`.
const std = @import("std");
const tree = @import("../tree.zig");
const expressions = @import("expressions.zig");
const Reader = @import("reader.zig").Reader;
const Error = @import("reader.zig").Error;
const Token = @import("reader.zig").Token;
const Span = @import("../source.zig").Span;
const Expr = tree.Expr;

pub fn letter(reader: *Reader, token: Token) Error!u21 {
    const inside = reader.textOf(token)[1 .. token.span.to - token.span.from - 1];
    if (inside[0] != '\\') {
        return std.unicode.utf8Decode(inside) catch reader.refuse(token.span.from, "this is not one letter");
    }

    var at = token.span.from + 1;
    const value = try escaped(reader, &at);
    if (at != token.span.to - 1) return reader.refuse(token.span.from, "this is more than one letter");
    return value;
}

pub fn pieces(reader: *Reader, token: Token) Error![]const Expr.Piece {
    const text = reader.source.text;
    const inside: Inside = if (token.tag == .long_text)
        try insideLong(reader, token)
    else
        .{ .from = token.span.from + 1, .to = token.span.to - 1, .edge = "" };

    var found: std.ArrayList(Expr.Piece) = .empty;
    var plain: std.ArrayList(u8) = .empty;
    var at = inside.from;
    while (at < inside.to) switch (text[at]) {
        '\\' => {
            const value = try escaped(reader, &at);
            var bytes: [4]u8 = undefined;
            const size = std.unicode.utf8Encode(value, &bytes) catch return reader.refuse(at, "there is no such letter");
            try plain.appendSlice(reader.arena, bytes[0..size]);
        },
        '{' => {
            if (plain.items.len > 0) try found.append(reader.arena, .{ .text = try plain.toOwnedSlice(reader.arena) });
            const end = codeEnd(text, at);
            try found.append(reader.arena, .{ .code = try codeInside(reader, at, end) });
            at = end;
        },
        '\n' => {
            try plain.append(reader.arena, '\n');
            at = try pastEdge(reader, at + 1, inside.to, inside.edge);
        },
        else => |byte| {
            try plain.append(reader.arena, byte);
            at += 1;
        },
    };
    if (plain.items.len > 0) try found.append(reader.arena, .{ .text = plain.items });
    return found.items;
}

/// What stands between the quotes, and the spaces that every line of it begins with.
const Inside = struct { from: u32, to: u32, edge: []const u8 };

/// A long text begins on its own line, and is indented as far as the quotes that close it.
fn insideLong(reader: *Reader, token: Token) Error!Inside {
    const text = reader.source.text;
    const from = token.span.from + 3;
    const quotes = token.span.to - 3;
    const last_line_end = std.mem.lastIndexOfScalar(u8, text[0..quotes], '\n') orelse 0;
    const edge = text[@min(last_line_end + 1, quotes)..quotes];

    const has_own_lines = text[from] == '\n' and std.mem.trim(u8, edge, " ").len == 0;
    if (!has_own_lines) return reader.refuse(token.span.from, "\"\"\" stands at the end of a line, and the closing one on a line of its own");

    const to: u32 = @intCast(@max(last_line_end, from));
    return .{ .from = @min(try pastEdge(reader, from + 1, to, edge), to), .to = to, .edge = edge };
}

fn pastEdge(reader: *Reader, start: u32, end: u32, edge: []const u8) Error!u32 {
    const line = reader.source.text[@min(start, end)..end];
    if (std.mem.startsWith(u8, line, edge)) return start + @as(u32, @intCast(edge.len));

    // An empty line needs no spaces.
    const spaces = std.mem.indexOfNone(u8, line, " ") orelse line.len;
    const is_empty = spaces == line.len or line[spaces] == '\n';
    if (is_empty) return start + @as(u32, @intCast(spaces));

    return reader.mistakes.fail(reader.source, .{ .from = start, .to = start + 1 }, "this line begins before the closing \"\"\"", .{});
}

/// The value between the `{` at `from` and the `}` before `to`.
fn codeInside(reader: *Reader, from: u32, to: u32) Error!*const Expr {
    var inner = try Reader.init(reader.arena, reader.source, .{ .from = from + 1, .to = to - 1 }, reader.mistakes);
    if (inner.at(.end)) return reader.mistakes.fail(reader.source, .{ .from = from, .to = to }, "nothing between {{ }}. Write \\{{ for the sign itself", .{});

    const value = try expressions.expression(&inner);
    if (!inner.at(.end)) return inner.fail("wanted }");
    return value;
}

/// The place after the `}`. The tokens were cut already, so there is one.
fn codeEnd(text: []const u8, from: u32) u32 {
    var open_braces: usize = 0;
    var at = from;
    while (true) : (at += 1) switch (text[at]) {
        '{' => open_braces += 1,
        '}' => {
            open_braces -= 1;
            if (open_braces == 0) return at + 1;
        },
        '\'', '"' => |quote| at = closingQuote(text, at, quote),
        else => {},
    };
}

fn closingQuote(text: []const u8, from: u32, quote: u8) u32 {
    var at = from + 1;
    while (text[at] != quote) : (at += 1) {
        if (text[at] == '\\') {
            at += 1;
        } else if (quote == '"' and text[at] == '{') {
            at = closingBrace(text, at);
        }
    }
    return at;
}

/// The `}` of code in a text that itself stands in code.
fn closingBrace(text: []const u8, from: u32) u32 {
    var open_braces: usize = 1;
    var at = from;
    while (open_braces > 0) {
        at += 1;
        switch (text[at]) {
            '{' => open_braces += 1,
            '}' => open_braces -= 1,
            '"' => at = closingQuote(text, at, '"'),
            else => {},
        }
    }
    return at;
}

/// `at` stands on the `\` and moves past everything that belongs to it.
fn escaped(reader: *Reader, at: *u32) Error!u21 {
    const text = reader.source.text;
    const from = at.*;
    const sign: Span = .{ .from = from, .to = from + 2 };
    at.* += 2;
    return switch (text[from + 1]) {
        'n' => '\n',
        't' => '\t',
        'r' => '\r',
        '0' => 0,
        '\\', '"', '\'', '{', '}' => |same| same,
        'u' => {
            const close = std.mem.indexOfScalarPos(u8, text, from, '}') orelse from;
            const has_digits = text[from + 2] == '{' and close > from + 3;
            const digits = if (has_digits) text[from + 3 .. close] else "";
            at.* = @intCast(close + 1);
            return std.fmt.parseInt(u21, digits, 16) catch
                reader.mistakes.fail(reader.source, sign, "write a letter by its number like \\u{{1F600}}", .{});
        },
        else => |unknown| reader.mistakes.fail(reader.source, sign, "\\{c} means nothing. Write \\\\ for the sign itself", .{unknown}),
    };
}
