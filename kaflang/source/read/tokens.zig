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
    /// Only known when it was read.
    role: Role = .usual,

    /// What the same sign or word can mean in different places.
    pub const Role = enum {
        usual,
        /// `-` in `a - b`, and not in `-a`. `<` in `a < b`, and not in `Ring<int>`.
        between,
        /// `match` where it asks, and is no name.
        word,
        /// `*` in `fn *(times: float)`.
        name,
        /// `m` in `(1, 2)m`.
        unit,
    };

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

        pub fn isWord(self: Tag) bool {
            return @backingInt(self) >= @backingInt(Tag.import) and @backingInt(self) <= @backingInt(Tag.null);
        }
    };
};

const words = blk: {
    const first = @backingInt(Token.Tag.import);
    const last = @backingInt(Token.Tag.null);
    const names = std.meta.fieldNames(Token.Tag)[first .. last + 1];
    var list: [names.len]struct { []const u8, Token.Tag } = undefined;
    for (names, &list, first..) |name, *word, number| word.* = .{ name, @fromBackingInt(number) };
    break :blk std.StaticStringMap(Token.Tag).initComptime(list);
};

const signs = std.meta.fieldNames(Token.Tag)[@backingInt(Token.Tag.@"..<")..];

/// The last token is always `end`.
pub fn cut(arena: std.mem.Allocator, source: *const Source, within: Span, mistakes: *Mistakes) Mistakes.Error![]Token {
    var list: std.ArrayList(Token) = .empty;
    var cutter: Cutter = .{ .source = source, .text = source.text[0..within.to], .at = within.from, .mistakes = mistakes };
    while (true) {
        const token = try cutter.next();
        try list.append(arena, token);
        if (token.tag == .end) return list.items;
    }
}

/// The place after the `}` that closes the code whose `{` stands at `from`, in a text that was cut before.
pub fn codeEnd(source: *const Source, from: u32, mistakes: *Mistakes) Mistakes.Error!u32 {
    var cutter: Cutter = .{ .source = source, .text = source.text, .at = from, .mistakes = mistakes };
    try cutter.skipCode(from);
    return cutter.at;
}

const Cutter = struct {
    source: *const Source,
    text: []const u8,
    at: u32,
    mistakes: *Mistakes,

    fn next(self: *Cutter) Mistakes.Error!Token {
        const new_line = try self.skipSpace();
        const from = self.at;
        const tag = try self.skipToken();
        return .{ .tag = tag, .span = .{ .from = from, .to = self.at }, .first = new_line or tag == .end };
    }

    /// Goes past spaces and comments, and says whether a line began.
    fn skipSpace(self: *Cutter) Mistakes.Error!bool {
        var new_line = self.at == 0;
        while (self.at < self.text.len) : (self.at += 1) switch (self.text[self.at]) {
            ' ', '\r' => {},
            '\n' => new_line = true,
            '\t' => return self.fail(self.at, "indent with four spaces, not with a tab"),
            '/' => {
                if (!self.sees("//")) break;
                const line_end = std.mem.indexOfScalarPos(u8, self.text, self.at, '\n') orelse self.text.len;
                self.at = @intCast(line_end - 1);
            },
            else => break,
        };
        return new_line;
    }

    fn skipToken(self: *Cutter) Mistakes.Error!Token.Tag {
        const from = self.at;
        if (from == self.text.len) return .end;

        switch (self.text[from]) {
            'a'...'z', 'A'...'Z', '_' => {
                self.skipWhile(isNamePart);
                return words.get(self.text[from..self.at]) orelse .name;
            },
            '0'...'9' => {
                self.skipNumber();
                return .number;
            },
            '\'' => {
                try self.skipLetter();
                return .letter;
            },
            '"' => {
                const is_long = self.sees("\"\"\"");
                try self.skipText();
                return if (is_long) .long_text else .text;
            },
            else => return self.skipSign(),
        }
    }

    fn skipSign(self: *Cutter) Mistakes.Error!Token.Tag {
        inline for (signs) |sign| if (self.sees(sign)) {
            self.at += sign.len;
            return @field(Token.Tag, sign);
        };

        const from = self.at;
        self.at += std.unicode.utf8ByteSequenceLength(self.text[from]) catch 1;
        self.stayInside();
        if (self.text[from] == '#') return self.fail(from, "a comment begins with //");
        return self.fail(from, "this sign means nothing here");
    }

    fn sees(self: *const Cutter, what: []const u8) bool {
        return std.mem.startsWith(u8, self.text[self.at..], what);
    }

    fn peek(self: *const Cutter, ahead: usize) u8 {
        return if (self.at + ahead < self.text.len) self.text[self.at + ahead] else 0;
    }

    fn skipWhile(self: *Cutter, comptime wanted: fn (u8) bool) void {
        while (self.at < self.text.len and wanted(self.text[self.at])) self.at += 1;
    }

    fn stayInside(self: *Cutter) void {
        self.at = @min(self.at, @as(u32, @intCast(self.text.len)));
    }

    fn fail(self: *Cutter, from: u32, comptime what: []const u8) Mistakes.Error {
        return self.mistakes.fail(self.source, .{ .from = from, .to = @max(self.at, from + 1) }, "{s}", .{what});
    }

    fn skipNumber(self: *Cutter) void {
        if (self.sees("0x")) {
            self.at += 2;
            return self.skipWhile(isHexDigit);
        }
        if (self.sees("0b")) {
            self.at += 2;
            return self.skipWhile(isDigit);
        }

        self.skipWhile(isDigit);
        if (self.peek(0) == '.' and std.ascii.isDigit(self.peek(1))) {
            self.at += 1;
            self.skipWhile(isDigit);
        }
        self.skipExponent();
        self.skipUnit();
    }

    fn skipExponent(self: *Cutter) void {
        const has_sign = self.peek(1) == '-' or self.peek(1) == '+';
        const digits: u32 = if (has_sign) 2 else 1;
        if (self.peek(0) != 'e' or !std.ascii.isDigit(self.peek(digits))) return;

        self.at += digits;
        self.skipWhile(isDigit);
    }

    /// `m`, `m/s` or `kg*m/s`
    fn skipUnit(self: *Cutter) void {
        self.skipWhile(std.ascii.isAlphabetic);
        while (self.isInsideUnit()) {
            self.at += 1;
            self.skipWhile(std.ascii.isAlphabetic);
        }
    }

    /// Whether a `/` or `*` stands here, with a letter on both sides.
    fn isInsideUnit(self: *const Cutter) bool {
        const at_sign = self.peek(0) == '/' or self.peek(0) == '*';
        return at_sign and std.ascii.isAlphabetic(self.peek(1)) and std.ascii.isAlphabetic(self.text[self.at - 1]);
    }

    fn skipLetter(self: *Cutter) Mistakes.Error!void {
        const from = self.at;
        self.at += 1;
        if (self.peek(0) == '\\') {
            const by_number = self.peek(1) == 'u';
            self.at += 2;
            if (by_number) self.at = @intCast((std.mem.indexOfScalarPos(u8, self.text, self.at, '}') orelse self.at) + 1);
        } else {
            self.at += std.unicode.utf8ByteSequenceLength(self.peek(0)) catch 1;
        }
        self.stayInside();

        const is_empty = self.at == from + 1;
        if (is_empty or self.peek(0) != '\'') return self.fail(from, "one letter stands between ' and '. A text has \" around it");
        self.at += 1;
    }

    fn skipText(self: *Cutter) Mistakes.Error!void {
        const from = self.at;
        const is_long = self.sees("\"\"\"");
        const quotes: []const u8 = if (is_long) "\"\"\"" else "\"";
        self.at += @intCast(quotes.len);

        while (self.at < self.text.len) {
            if (self.sees(quotes)) {
                self.at += @intCast(quotes.len);
                return;
            }
            switch (self.text[self.at]) {
                '\\' => self.at += 2,
                '{' => try self.skipCode(from),
                '\n' => if (is_long) {
                    self.at += 1;
                } else break,
                else => self.at += 1,
            }
        }
        self.stayInside();
        if (is_long) return self.fail(from, "this text is never closed");
        return self.fail(from, "this text does not end in its line. One of several lines stands between \"\"\" and \"\"\"");
    }

    /// Code inside the `{ }` of a text may hold texts of its own.
    fn skipCode(self: *Cutter, text_start: u32) Mistakes.Error!void {
        var open_braces: usize = 0;
        while (self.at < self.text.len) switch (self.text[self.at]) {
            '{' => {
                open_braces += 1;
                self.at += 1;
            },
            '}' => {
                open_braces -= 1;
                self.at += 1;
                if (open_braces == 0) return;
            },
            '"' => try self.skipText(),
            '\'' => try self.skipLetter(),
            '\n' => break,
            else => self.at += 1,
        };
        return self.fail(text_start, "a { in this text is never closed. Write \\{ for the sign itself");
    }
};

fn isDigit(byte: u8) bool {
    return std.ascii.isDigit(byte) or byte == '_';
}

fn isHexDigit(byte: u8) bool {
    return std.ascii.isHex(byte) or byte == '_';
}

fn isNamePart(byte: u8) bool {
    return std.ascii.isAlphanumeric(byte) or byte == '_';
}
