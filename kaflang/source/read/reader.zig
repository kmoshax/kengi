//! Walks over the words and signs of a file, and holds what everything that reads needs.
const std = @import("std");
const tree = @import("../tree.zig");
const tokens = @import("tokens.zig");
const habits = @import("../habits.zig");
const Source = @import("../source.zig").Source;
const Span = @import("../source.zig").Span;
const Mistakes = @import("../source.zig").Mistakes;
pub const Token = tokens.Token;
const Tag = Token.Tag;

pub const Error = Mistakes.Error;

pub const Reader = struct {
    arena: std.mem.Allocator,
    source: *const Source,
    mistakes: *Mistakes,
    tokens: []Token,
    position: usize = 0,
    /// How many `(` and `[` are open. Lines do not end inside them.
    open_brackets: u32 = 0,
    /// Between `if` and its `{`, which belongs to the `if` and to nothing else.
    in_head: bool = false,
    /// How far inside of other things this is.
    depth: u32 = 0,
    /// Where the declaration or statement that is being read begins.
    start: usize = 0,

    pub fn init(arena: std.mem.Allocator, source: *const Source, within: Span, mistakes: *Mistakes) Error!Reader {
        return .{
            .arena = arena,
            .source = source,
            .mistakes = mistakes,
            .tokens = try tokens.cut(arena, source, within, mistakes),
        };
    }

    pub fn ofAll(arena: std.mem.Allocator, source: *const Source, mistakes: *Mistakes) Error!Reader {
        return .init(arena, source, .{ .from = 0, .to = @intCast(source.text.len) }, mistakes);
    }

    pub fn now(self: *const Reader) Token {
        return self.tokens[self.position];
    }

    pub fn next(self: *const Reader) Token {
        return self.tokens[@min(self.position + 1, self.tokens.len - 1)];
    }

    pub fn before(self: *const Reader) Token {
        return self.tokens[self.position - 1];
    }

    pub fn at(self: *const Reader, tag: Tag) bool {
        return self.now().tag == tag;
    }

    pub fn atAny(self: *const Reader, comptime tags: []const Tag) bool {
        return std.mem.indexOfScalar(Tag, tags, self.now().tag) != null;
    }

    /// Like `at`, but not when something new began.
    pub fn follows(self: *const Reader, tag: Tag) bool {
        return self.at(tag) and self.goesOn();
    }

    /// A line also goes on when the next one begins with what needs something before it. `-` and `&` may begin a value.
    pub fn goesOn(self: *const Reader) bool {
        return self.sameLine() or switch (self.now().tag) {
            .@"||", .@"&&", .@"??", .@"?", .@"catch", .@"==", .@"!=", .@"<", .@">", .@"<=", .@">=" => true,
            .@"+", .@"*", .@"/", .@"%", .@"|", .@"^", .@"+%", .@"-%", .@"*%", .@"<<" => true,
            else => false,
        };
    }

    pub fn sameLine(self: *const Reader) bool {
        return !self.now().first or self.open_brackets > 0;
    }

    /// Nothing stands between this and what was before it.
    pub fn touches(self: *const Reader) bool {
        return self.position > 0 and self.now().span.from == self.before().span.to;
    }

    /// Nothing stands between this and what comes after it.
    pub fn nextTouches(self: *const Reader) bool {
        return self.next().span.from == self.now().span.to;
    }

    pub fn textOf(self: *const Reader, token: Token) []const u8 {
        return self.source.cut(token.span);
    }

    /// One of the nine words that mean something only where they begin something.
    pub fn atWord(self: *const Reader, word: []const u8, comptime then: []const Tag) bool {
        const is_word = self.at(.name) and std.mem.eql(u8, self.textOf(self.now()), word);
        const goes_on = !self.next().first and std.mem.indexOfScalar(Tag, then, self.next().tag) != null;
        return is_word and goes_on;
    }

    pub fn take(self: *Reader) Token {
        const token = self.now();
        if (token.tag != .end) self.position += 1;
        return token;
    }

    /// The same, for what can mean several things.
    pub fn takeAs(self: *Reader, role: Token.Role) Token {
        self.tokens[self.position].role = role;
        return self.take();
    }

    pub fn eat(self: *Reader, tag: Tag) bool {
        if (!self.at(tag)) return false;
        _ = self.take();
        return true;
    }

    pub fn need(self: *Reader, comptime tag: Tag) Error!void {
        if (!self.eat(tag)) return self.fail("wanted " ++ @tagName(tag));
    }

    /// Any name.
    pub fn name(self: *Reader) Error!tree.Name {
        if (self.now().tag.isWord()) return self.fail("this word belongs to the language");
        if (!self.at(.name)) return self.fail("wanted a name");
        return self.nameOf(self.take());
    }

    /// The name of a type.
    pub fn bigName(self: *Reader) Error!tree.Name {
        if (self.at(.name) and !isBig(self.textOf(self.now()))) return self.fail("a type begins with a capital letter");
        return self.name();
    }

    /// The name of anything but a type.
    pub fn smallName(self: *Reader) Error!tree.Name {
        if (self.at(.name) and isBig(self.textOf(self.now()))) return self.fail("only a type begins with a capital letter");
        return self.name();
    }

    /// After a dot, the words of the language are names like any other.
    pub fn anyName(self: *Reader) Error!tree.Name {
        if (!self.at(.name) and !self.now().tag.isWord()) return self.fail("wanted a name");
        return self.nameOf(self.take());
    }

    fn nameOf(self: *const Reader, token: Token) tree.Name {
        return .{ .text = self.textOf(token), .span = token.span };
    }

    /// Everything that works on the tree calls itself for each level of it, and has only so much room for that.
    /// Whoever calls this puts `depth` back.
    pub fn goDeeper(self: *Reader) Error!void {
        self.depth += 1;
        if (self.depth > 1000) return self.mistakes.fail(self.source, self.now().span, "this is nested too deep", .{});
    }

    /// `one, two, three)`, after the opening bracket. The last comma may stay.
    pub fn list(self: *Reader, comptime T: type, comptime close: Tag, each: *const fn (*Reader) Error!T) Error![]const T {
        const was_in_head = self.in_head;
        self.in_head = false;
        self.open_brackets += 1;
        defer self.in_head = was_in_head;
        defer self.open_brackets -= 1;

        var found: std.ArrayList(T) = .empty;
        while (!self.eat(close)) {
            try found.append(self.arena, try each(self));
            if (self.at(close) or self.eat(.@",")) continue;

            const from = self.now().span.from;
            if (self.at(.@"=")) return self.refuse(from, "a name stands before a :, as in Point(x: 1, y: 2)");
            if (self.at(.@"!")) return self.refuse(from, no_sign_behind);
            return self.fail("wanted , or " ++ @tagName(close));
        }
        return found.items;
    }

    /// `{`, one on each line, and `}`.
    pub fn block(self: *Reader, comptime T: type, each: *const fn (*Reader) Error!T) Error![]const T {
        const brackets_outside = self.open_brackets;
        const was_in_head = self.in_head;
        self.open_brackets = 0;
        self.in_head = false;
        defer self.open_brackets = brackets_outside;
        defer self.in_head = was_in_head;

        const open = self.now();
        try self.need(.@"{");

        var found: std.ArrayList(T) = .empty;
        while (!self.eat(.@"}")) {
            if (self.at(.end)) return self.mistakes.fail(self.source, open.span, "this {{ is never closed", .{});
            self.start = self.position;
            try found.append(self.arena, try each(self));
            if (!self.now().first and !self.at(.@"}")) return self.wantNewLine();
        }
        return found.items;
    }

    fn wantNewLine(self: *Reader) Error {
        const from = self.now().span.from;
        return switch (self.now().tag) {
            .@"->" => self.refuse(from, "a function without a name is written n => n + 1, or (a, b) => a + b"),
            .@"{" => self.refuse(from, "only a call that stands alone has contents in { }. A value is made with its name: Point(x: 1, y: 2)"),
            .@"!" => self.refuse(from, no_sign_behind),
            else => self.fail("wanted a new line"),
        };
    }

    const no_sign_behind = "a ! stands only behind a type. a ?? b says what counts when a is missing";

    /// Says what was found instead.
    pub fn fail(self: *Reader, comptime what: []const u8) Error {
        try self.lookForHabits();
        const token = self.now();
        if (token.tag == .end) return self.mistakes.fail(self.source, self.lastSpan(), "{s}, but the file ends here", .{what});
        if (token.tag == .@";") return self.mistakes.fail(self.source, token.span, "a line ends by itself, without ;", .{});

        const line_ended = token.first and self.open_brackets == 0 and self.position != self.start;
        if (line_ended) {
            const end = self.lastSpan().to;
            return self.mistakes.fail(self.source, .{ .from = end, .to = end + 1 }, "{s}, but the line ends here", .{what});
        }

        return self.mistakes.fail(self.source, token.span, "{s}, found {s}", .{ what, self.textOf(token) });
    }

    /// Somebody may have written what another language calls this: here, just before, or at the beginning of the line.
    pub fn lookForHabits(self: *Reader) Error!void {
        var first = self.position;
        while (first > 0 and !self.tokens[first].first) first -= 1;
        for ([_]usize{ self.position, self.position -| 1, first }) |place| {
            const token = self.tokens[place];
            const sentence = if (token.tag == .name and place >= first) habits.sentenceFor(self.textOf(token)) else null;
            if (sentence) |said| return self.mistakes.fail(self.source, token.span, "there is no {s} here: {s}", .{ self.textOf(token), said });
        }
    }

    /// The same, about everything since `from`.
    pub fn refuse(self: *Reader, from: u32, comptime what: []const u8) Error {
        return self.mistakes.fail(self.source, self.since(from), "{s}", .{what});
    }

    fn lastSpan(self: *const Reader) Span {
        return if (self.position > 0) self.before().span else self.now().span;
    }

    pub fn since(self: *const Reader, from: u32) Span {
        return .{ .from = from, .to = @max(from, self.lastSpan().to) };
    }

    /// The next one begins at the edge of the file.
    pub fn skipToNextItem(self: *Reader) void {
        self.open_brackets = 0;
        self.in_head = false;
        while (self.now().tag != .end) {
            _ = self.take();
            const from = self.now().span.from;
            const at_edge = from == 0 or self.source.text[from - 1] == '\n';
            if (at_edge and self.now().first and !self.at(.@"}")) return;
        }
    }

    /// Keeps something for as long as the tree lives.
    pub fn keep(self: *const Reader, value: anytype) Error!*const @TypeOf(value) {
        const place = try self.arena.create(@TypeOf(value));
        place.* = value;
        return place;
    }
};

pub fn isBig(text: []const u8) bool {
    return std.ascii.isUpper(text[0]);
}
