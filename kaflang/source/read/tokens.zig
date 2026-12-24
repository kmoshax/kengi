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
    var cutter: Cutter = .{ .source = source, .text = source.text[0..within.to], .at = within.from, .mistakes = mistakes };
    while (true) {
        const token = try cutter.next();
        try list.append(arena, token);
        if (token.tag == .end) return list.items;
    }
}

const Cutter = struct {
    source: *const Source,
    text: []const u8,
    at: u32,
    mistakes: *Mistakes,

    fn next(self: *Cutter) Mistakes.Error!Token {
        var first = self.at == 0;
        while (self.at < self.text.len) : (self.at += 1) switch (self.text[self.at]) {
            ' ' => {},
            '\r' => {},
            '\n' => first = true,
            '\t' => return self.fail(self.at, "indent with four spaces, not with a tab"),
            '/' => {
                if (!self.sees("//")) break;
                self.at = @intCast(std.mem.indexOfScalarPos(u8, self.text, self.at, '\n') orelse self.text.len);
                self.at -= 1;
            },
            else => break,
        };
        const from = self.at;
        const tag = try self.one();
        return .{ .tag = tag, .span = .{ .from = from, .to = self.at }, .first = first or tag == .end };
    }

    fn one(self: *Cutter) Mistakes.Error!Token.Tag {
        const from = self.at;
        if (from == self.text.len) return .end;
        switch (self.text[from]) {
            'a'...'z', 'A'...'Z', '_' => {
                self.run(isNamePart);
                return words.get(self.text[from..self.at]) orelse .name;
            },
            '0'...'9' => {
                self.number();
                return .number;
            },
            '\'' => {
                try self.skipLetter();
                return .letter;
            },
            '"' => {
                const long = self.sees("\"\"\"");
                try self.skipText();
                return if (long) .long_text else .text;
            },
            else => {},
        }
        inline for (signs) |sign| if (self.sees(sign)) {
            self.at += sign.len;
            return @field(Token.Tag, sign);
        };
        self.at += std.unicode.utf8ByteSequenceLength(self.text[from]) catch 1;
        self.at = @min(self.at, @as(u32, @intCast(self.text.len)));
        return self.fail(from, "this sign means nothing here");
    }

    fn sees(self: *const Cutter, what: []const u8) bool {
        return std.mem.startsWith(u8, self.text[self.at..], what);
    }

    fn peek(self: *const Cutter, ahead: usize) u8 {
        return if (self.at + ahead < self.text.len) self.text[self.at + ahead] else 0;
    }

    fn run(self: *Cutter, comptime wanted: fn (u8) bool) void {
        while (self.at < self.text.len and wanted(self.text[self.at])) self.at += 1;
    }

    fn fail(self: *Cutter, from: u32, comptime what: []const u8) Mistakes.Error {
        return self.mistakes.fail(self.source, .{ .from = from, .to = @max(self.at, from + 1) }, "{s}", .{what});
    }

    fn number(self: *Cutter) void {
        if (self.sees("0x")) {
            self.at += 2;
            return self.run(isHexDigit);
        }
        if (self.sees("0b")) {
            self.at += 2;
            return self.run(isDigit);
        }
        self.run(isDigit);
        if (self.peek(0) == '.' and std.ascii.isDigit(self.peek(1))) {
            self.at += 1;
            self.run(isDigit);
        }
        const sign: usize = if (self.peek(1) == '-' or self.peek(1) == '+') 2 else 1;
        if (self.peek(0) == 'e' and std.ascii.isDigit(self.peek(sign))) {
            self.at += @intCast(sign);
            self.run(isDigit);
        }
        self.run(std.ascii.isAlphabetic);
        while ((self.peek(0) == '/' or self.peek(0) == '*') and std.ascii.isAlphabetic(self.peek(1)) and std.ascii.isAlphabetic(self.text[self.at - 1])) {
            self.at += 1;
            self.run(std.ascii.isAlphabetic);
        }
    }

    fn skipLetter(self: *Cutter) Mistakes.Error!void {
        const from = self.at;
        self.at += 1;
        if (self.peek(0) == '\\') {
            self.at += 2;
            if (self.text[self.at - 1] == 'u') self.at = @intCast((std.mem.indexOfScalarPos(u8, self.text, self.at, '}') orelse self.at) + 1);
        } else self.at += std.unicode.utf8ByteSequenceLength(self.peek(0)) catch 1;
        self.at = @min(self.at, @as(u32, @intCast(self.text.len)));
        if (self.peek(0) != '\'' or self.at == from + 1) return self.fail(from, "one letter stands between ' and '. A text has \" around it");
        self.at += 1;
    }

    /// Code inside `{ }` may hold texts of its own.
    fn skipText(self: *Cutter) Mistakes.Error!void {
        const from = self.at;
        const quotes: []const u8 = if (self.sees("\"\"\"")) "\"\"\"" else "\"";
        self.at += @intCast(quotes.len);
        while (self.at < self.text.len) {
            if (self.sees(quotes)) {
                self.at += @intCast(quotes.len);
                return;
            }
            switch (self.text[self.at]) {
                '\\' => self.at += 2,
                '{' => try self.skipCode(from),
                '\n' => if (quotes.len == 1) break else {
                    self.at += 1;
                },
                else => self.at += 1,
            }
        }
        self.at = @min(self.at, @as(u32, @intCast(self.text.len)));
        return self.fail(from, "this text is never closed");
    }

    fn skipCode(self: *Cutter, text: u32) Mistakes.Error!void {
        var deep: usize = 0;
        while (self.at < self.text.len) switch (self.text[self.at]) {
            '{' => {
                deep += 1;
                self.at += 1;
            },
            '}' => {
                deep -= 1;
                self.at += 1;
                if (deep == 0) return;
            },
            '"' => try self.skipText(),
            '\'' => try self.skipLetter(),
            '\n' => break,
            else => self.at += 1,
        };
        return self.fail(text, "a { in this text is never closed. Write \\{ for the sign itself");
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
