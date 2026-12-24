//! Reads what stands between quotes: signs written with `\`, and code in `{ }`.
const std = @import("std");
const tree = @import("../tree.zig");
const reader = @import("reader.zig");
const expressions = @import("expressions.zig");
const Reader = reader.Reader;
const Error = reader.Error;
const Piece = tree.Expr.Piece;

pub fn letter(r: *Reader, token: reader.Token) Error!u21 {
    const inside = r.textOf(token);
    if (inside[1] == '\\') {
        var i = token.span.from + 1;
        const c = try escaped(r, &i);
        if (i != token.span.to - 1) return r.refuse(token.span.from, "this is more than one letter");
        return c;
    }
    return std.unicode.utf8Decode(inside[1 .. inside.len - 1]) catch r.refuse(token.span.from, "this is not one letter");
}

pub fn pieces(r: *Reader, token: reader.Token) Error![]const Piece {
    const text = r.source.text;
    const long = token.tag == .long_text;
    var i = token.span.from + @as(u32, if (long) 3 else 1);
    var end = token.span.to - @as(u32, if (long) 3 else 1);
    // A long text begins on its own line, and is indented as far as the quotes that close it.
    var edge: []const u8 = "";
    if (long) {
        const last = std.mem.lastIndexOfScalar(u8, text[0..end], '\n') orelse 0;
        edge = text[@min(last + 1, end)..end];
        if (text[i] != '\n' or std.mem.trim(u8, edge, " ").len > 0) return r.refuse(token.span.from, "\"\"\" stands at the end of a line, and the closing one on a line of its own");
        end = @intCast(@max(last, i));
        i = @min(try pastEdge(r, i + 1, end, edge), end);
    }

    var out: std.ArrayList(Piece) = .empty;
    var plain: std.ArrayList(u8) = .empty;
    while (i < end) switch (text[i]) {
        '\\' => {
            const c = try escaped(r, &i);
            var bytes: [4]u8 = undefined;
            const size = std.unicode.utf8Encode(c, &bytes) catch return r.refuse(i, "there is no such letter");
            try plain.appendSlice(r.arena, bytes[0..size]);
        },
        '{' => {
            if (plain.items.len > 0) try out.append(r.arena, .{ .text = try plain.toOwnedSlice(r.arena) });
            const from = i;
            i = try codeEnd(r, i);
            var inner = try Reader.init(r.arena, r.source, .{ .from = from + 1, .to = i - 1 }, r.mistakes);
            if (inner.at(.end)) return r.mistakes.fail(r.source, .{ .from = from, .to = i }, "nothing between {{ }}. Write \\{{ for the sign itself", .{});
            const value = try expressions.expression(&inner);
            if (!inner.at(.end)) return inner.fail("wanted }");
            try out.append(r.arena, .{ .code = value });
        },
        '\n' => {
            try plain.append(r.arena, '\n');
            i = try pastEdge(r, i + 1, end, edge);
        },
        else => |c| {
            try plain.append(r.arena, c);
            i += 1;
        },
    };
    if (plain.items.len > 0) try out.append(r.arena, .{ .text = plain.items });
    return out.items;
}

fn pastEdge(r: *Reader, start: u32, end: u32, edge: []const u8) Error!u32 {
    const line = r.source.text[@min(start, end)..end];
    if (std.mem.startsWith(u8, line, edge)) return start + @as(u32, @intCast(edge.len));
    // An empty line needs no spaces.
    const spaces = std.mem.indexOfNone(u8, line, " ") orelse line.len;
    if (spaces == line.len or line[spaces] == '\n') return start + @as(u32, @intCast(spaces));
    return r.mistakes.fail(r.source, .{ .from = start, .to = start + 1 }, "this line begins before the closing \"\"\"", .{});
}

/// The place after the `}`. The tokens were cut already, so there is one.
fn codeEnd(r: *Reader, from: u32) Error!u32 {
    const text = r.source.text;
    var deep: usize = 0;
    var i = from;
    while (true) : (i += 1) switch (text[i]) {
        '{' => deep += 1,
        '}' => {
            deep -= 1;
            if (deep == 0) return i + 1;
        },
        '\'' => i = skipQuoted(text, i, '\''),
        '"' => i = skipQuoted(text, i, '"'),
        else => {},
    };
}
fn skipQuoted(text: []const u8, from: u32, quote: u8) u32 {
    var i = from + 1;
    while (text[i] != quote) : (i += 1) if (text[i] == '\\') {
        i += 1;
    } else if (quote == '"' and text[i] == '{') {
        var deep: usize = 1;
        while (deep > 0) {
            i += 1;
            switch (text[i]) {
                '{' => deep += 1,
                '}' => deep -= 1,
                '"' => i = skipQuoted(text, i, '"'),
                else => {},
            }
        }
    };
    return i;
}

/// `i` stands on the `\` and moves past everything that belongs to it.
fn escaped(r: *Reader, i: *u32) Error!u21 {
    const text = r.source.text;
    const from = i.*;
    i.* += 2;
    return switch (text[from + 1]) {
        'n' => '\n',
        't' => '\t',
        'r' => '\r',
        '0' => 0,
        '\\', '"', '\'', '{', '}' => |c| c,
        'u' => {
            const close = std.mem.indexOfScalarPos(u8, text, from, '}') orelse from;
            const digits = if (text[from + 2] == '{' and close > from + 3) text[from + 3 .. close] else "";
            i.* = @intCast(close + 1);
            const value = std.fmt.parseInt(u21, digits, 16) catch null;
            return value orelse r.mistakes.fail(r.source, .{ .from = from, .to = from + 2 }, "write a letter by its number like \\u{{1F600}}", .{});
        },
        else => r.mistakes.fail(r.source, .{ .from = from, .to = from + 2 }, "\\{c} means nothing. Write \\\\ for the sign itself", .{text[from + 1]}),
    };
}
