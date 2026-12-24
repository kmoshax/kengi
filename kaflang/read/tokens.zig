//! Cuts the text of a file into words, numbers and signs.
const std = @import("std");
const Source = @import("../source.zig").Source;
const Span = @import("../source.zig").Span;
const Mistakes = @import("../source.zig").Mistakes;

pub const Token = struct {
    tag: Tag,
    span: Span,
    /// Nothing stands before it on its line.
    first: bool,

    pub const Tag = enum {
        name,
        /// With the unit that touches it: `10m/s`.
        number,
        color,
        letter,
        text,
        long_text,
        end,
        // The words that belong to the language.
        import,
        @"pub",
        @"const",
        @"struct",
        @"enum",
        @"fn",
        let,
        @"var",
        @"if",
        @"else",
        @"for",
        in,
        @"while",
        @"return",
        @"break",
        @"continue",
        @"defer",
        @"try",
        @"catch",
        fail,
        wait,
        as,
        self,
        true,
        false,
        null,
        // Signs, the longest first, because `..<` must not be read as `..`.
        @"..<",
        @"..=",
        @"=>",
        @"->",
        @"??",
        @"?.",
        @"&&",
        @"||",
        @"..",
        @"+%",
        @"-%",
        @"*%",
        @"<<",
        @"+=",
        @"-=",
        @"*=",
        @"/=",
        @"%=",
        @"==",
        @"!=",
        @"<=",
        @">=",
        @"&=",
        @"|=",
        @"^=",
        @"+",
        @"-",
        @"*",
        @"/",
        @"%",
        @"=",
        @"<",
        @">",
        @"(",
        @")",
        @".",
        @",",
        @":",
        @";",
        @"[",
        @"]",
        @"{",
        @"}",
        @"?",
        @"!",
        @"&",
        @"^",
        @"|",
        @"~",

        pub fn isWord(t: Tag) bool {
            return @backingInt(t) >= @backingInt(Tag.import) and @backingInt(t) <= @backingInt(Tag.null);
        }
    };
};

const words = blk: {
    const from = @backingInt(Token.Tag.import);
    const names = std.meta.fieldNames(Token.Tag)[from .. @backingInt(Token.Tag.null) + 1];
    var list: [names.len]struct { []const u8, Token.Tag } = undefined;
    for (names, &list, from..) |name, *to, i| to.* = .{ name, @fromBackingInt(i) };
    break :blk std.StaticStringMap(Token.Tag).initComptime(list);
};
const signs = std.meta.fieldNames(Token.Tag)[@backingInt(Token.Tag.@"..<")..];

/// The last token is always `end`.
pub fn cut(arena: std.mem.Allocator, source: *const Source, within: Span, mistakes: *Mistakes) Mistakes.Error![]const Token {
    var list: std.ArrayList(Token) = .empty;
    var c: Cutter = .{ .source = source, .text = source.text[0..within.to], .at = within.from, .mistakes = mistakes };
    while (true) {
        const token = try c.next();
        try list.append(arena, token);
        if (token.tag == .end) return list.items;
    }
}

const Cutter = struct {
    source: *const Source,
    text: []const u8,
    at: u32,
    mistakes: *Mistakes,

    fn next(c: *Cutter) Mistakes.Error!Token {
        var first = c.at == 0;
        while (c.at < c.text.len) : (c.at += 1) switch (c.text[c.at]) {
            ' ' => {},
            '\r' => {},
            '\n' => first = true,
            '\t' => return c.fail(c.at, "indent with four spaces, not with a tab"),
            '/' => {
                if (!c.sees("//")) break;
                c.at = @intCast(std.mem.indexOfScalarPos(u8, c.text, c.at, '\n') orelse c.text.len);
                c.at -= 1;
            },
            else => break,
        };
        const from = c.at;
        const tag = try c.one();
        return .{ .tag = tag, .span = .{ .from = from, .to = c.at }, .first = first or tag == .end };
    }

    fn one(c: *Cutter) Mistakes.Error!Token.Tag {
        const from = c.at;
        if (from == c.text.len) return .end;
        switch (c.text[from]) {
            'a'...'z', 'A'...'Z', '_' => {
                c.run(isNamePart);
                return words.get(c.text[from..c.at]) orelse .name;
            },
            '0'...'9' => {
                c.number();
                return .number;
            },
            '#' => {
                c.at += 1;
                c.run(std.ascii.isHex);
                const size = c.at - from - 1;
                for (c.text[from..c.at]) |x| if (std.ascii.isLower(x)) return c.fail(from, "a color is written with capital letters, like #FF9E40");
                if (size != 6 and size != 8) return c.fail(from, "a color has 6 digits, or 8 when it can be seen through");
                return .color;
            },
            '\'' => {
                try c.skipLetter();
                return .letter;
            },
            '"' => {
                const long = c.sees("\"\"\"");
                try c.skipText();
                return if (long) .long_text else .text;
            },
            else => {},
        }
        inline for (signs) |sign| if (c.sees(sign)) {
            c.at += sign.len;
            return @field(Token.Tag, sign);
        };
        c.at += std.unicode.utf8ByteSequenceLength(c.text[from]) catch 1;
        c.at = @min(c.at, @as(u32, @intCast(c.text.len)));
        return c.fail(from, "this sign means nothing here");
    }

    fn sees(c: *const Cutter, what: []const u8) bool {
        return std.mem.startsWith(u8, c.text[c.at..], what);
    }
    fn peek(c: *const Cutter, ahead: usize) u8 {
        return if (c.at + ahead < c.text.len) c.text[c.at + ahead] else 0;
    }
    fn run(c: *Cutter, comptime wanted: fn (u8) bool) void {
        while (c.at < c.text.len and wanted(c.text[c.at])) c.at += 1;
    }
    fn fail(c: *Cutter, from: u32, comptime what: []const u8) Mistakes.Error {
        return c.mistakes.fail(c.source, .{ .from = from, .to = @max(c.at, from + 1) }, "{s}", .{what});
    }

    fn number(c: *Cutter) void {
        if (c.sees("0x")) {
            c.at += 2;
            return c.run(isHexDigit);
        }
        if (c.sees("0b")) {
            c.at += 2;
            return c.run(isDigit);
        }
        c.run(isDigit);
        if (c.peek(0) == '.' and std.ascii.isDigit(c.peek(1))) {
            c.at += 1;
            c.run(isDigit);
        }
        const sign: usize = if (c.peek(1) == '-' or c.peek(1) == '+') 2 else 1;
        if (c.peek(0) == 'e' and std.ascii.isDigit(c.peek(sign))) {
            c.at += @intCast(sign);
            c.run(isDigit);
        }
        c.run(std.ascii.isAlphabetic);
        while ((c.peek(0) == '/' or c.peek(0) == '*') and std.ascii.isAlphabetic(c.peek(1)) and std.ascii.isAlphabetic(c.text[c.at - 1])) {
            c.at += 1;
            c.run(std.ascii.isAlphabetic);
        }
    }

    fn skipLetter(c: *Cutter) Mistakes.Error!void {
        const from = c.at;
        c.at += 1;
        if (c.peek(0) == '\\') {
            c.at += 2;
            if (c.text[c.at - 1] == 'u') c.at = @intCast((std.mem.indexOfScalarPos(u8, c.text, c.at, '}') orelse c.at) + 1);
        } else c.at += std.unicode.utf8ByteSequenceLength(c.peek(0)) catch 1;
        c.at = @min(c.at, @as(u32, @intCast(c.text.len)));
        if (c.peek(0) != '\'' or c.at == from + 1) return c.fail(from, "one letter stands between ' and '. A text has \" around it");
        c.at += 1;
    }

    /// Code inside `{ }` may hold texts of its own.
    fn skipText(c: *Cutter) Mistakes.Error!void {
        const from = c.at;
        const quotes: []const u8 = if (c.sees("\"\"\"")) "\"\"\"" else "\"";
        c.at += @intCast(quotes.len);
        while (c.at < c.text.len) {
            if (c.sees(quotes)) {
                c.at += @intCast(quotes.len);
                return;
            }
            switch (c.text[c.at]) {
                '\\' => c.at += 2,
                '{' => try c.skipCode(from),
                '\n' => if (quotes.len == 1) break else {
                    c.at += 1;
                },
                else => c.at += 1,
            }
        }
        c.at = @min(c.at, @as(u32, @intCast(c.text.len)));
        return c.fail(from, "this text is never closed");
    }
    fn skipCode(c: *Cutter, text: u32) Mistakes.Error!void {
        var deep: usize = 0;
        while (c.at < c.text.len) switch (c.text[c.at]) {
            '{' => {
                deep += 1;
                c.at += 1;
            },
            '}' => {
                deep -= 1;
                c.at += 1;
                if (deep == 0) return;
            },
            '"' => try c.skipText(),
            '\'' => try c.skipLetter(),
            '\n' => break,
            else => c.at += 1,
        };
        return c.fail(text, "a { in this text is never closed. Write \\{ for the sign itself");
    }
};

fn isDigit(c: u8) bool {
    return std.ascii.isDigit(c) or c == '_';
}
fn isHexDigit(c: u8) bool {
    return std.ascii.isHex(c) or c == '_';
}
fn isNamePart(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_';
}
