//! Makes a tree out of the text of a file.
const std = @import("std");
const tree = @import("../tree.zig");
const tokens = @import("tokens.zig");
const items = @import("items.zig");
const Source = @import("../source.zig").Source;
const Span = @import("../source.zig").Span;
const Mistakes = @import("../source.zig").Mistakes;
pub const Token = tokens.Token;
const Tag = Token.Tag;

pub const Error = Mistakes.Error;

/// Whatever is wrong is added to `mistakes`. One mistake does not hide those in the declarations after it.
pub fn read(arena: std.mem.Allocator, source: *const Source, mistakes: *Mistakes) error{OutOfMemory}!tree.File {
    var reader = Reader.init(arena, source, .{ .from = 0, .to = @intCast(source.text.len) }, mistakes) catch |e| switch (e) {
        error.Mistake => return .{ .imports = &.{}, .items = &.{} },
        error.OutOfMemory => return error.OutOfMemory,
    };
    var imports: std.ArrayList(tree.Import) = .empty;
    var list: std.ArrayList(tree.Item) = .empty;
    while (reader.now().tag != .end) {
        one(&reader, &imports, &list) catch |e| switch (e) {
            error.Mistake => reader.skipToNextItem(),
            error.OutOfMemory => return error.OutOfMemory,
        };
    }
    return .{ .imports = imports.items, .items = list.items };
}

fn one(reader: *Reader, imports: *std.ArrayList(tree.Import), list: *std.ArrayList(tree.Item)) Error!void {
    reader.start = reader.i;
    if (reader.at(.import)) try imports.append(reader.arena, try items.import(reader)) else try list.append(reader.arena, try items.item(reader));
    if (reader.now().tag != .end and !reader.now().first) return reader.fail("wanted a new line");
}

pub const Reader = struct {
    arena: std.mem.Allocator,
    source: *const Source,
    mistakes: *Mistakes,
    tokens: []const Token,
    i: usize = 0,
    /// How many `(` and `[` are open. Lines do not end inside them.
    deep: u32 = 0,
    /// Between `if` and its `{`, which belongs to the `if` and to nothing else.
    head: bool = false,
    /// Where the declaration or statement that is being read begins.
    start: usize = 0,

    pub fn init(arena: std.mem.Allocator, source: *const Source, within: Span, mistakes: *Mistakes) Error!Reader {
        return .{ .arena = arena, .source = source, .mistakes = mistakes, .tokens = try tokens.cut(arena, source, within, mistakes) };
    }

    // ---- looking ----

    pub fn now(self: *const Reader) Token {
        return self.tokens[self.i];
    }

    pub fn next(self: *const Reader) Token {
        return self.tokens[@min(self.i + 1, self.tokens.len - 1)];
    }

    pub fn before(self: *const Reader) Token {
        return self.tokens[self.i - 1];
    }

    pub fn at(self: *const Reader, tag: Tag) bool {
        return self.now().tag == tag;
    }

    pub fn atAny(self: *const Reader, comptime tags: []const Tag) bool {
        return std.mem.indexOfScalar(Tag, tags, self.now().tag) != null;
    }

    /// Like `at`, but not when a new line began.
    pub fn follows(self: *const Reader, tag: Tag) bool {
        return self.at(tag) and self.sameLine();
    }

    pub fn sameLine(self: *const Reader) bool {
        return !self.now().first or self.deep > 0;
    }

    /// Nothing stands between this and what was before it.
    pub fn touches(self: *const Reader) bool {
        return self.i > 0 and self.now().span.from == self.before().span.to;
    }

    pub fn textOf(self: *const Reader, token: Token) []const u8 {
        return self.source.cut(token.span);
    }

    /// One of the nine words that mean something only where they begin something.
    pub fn atWord(self: *const Reader, word: []const u8, comptime then: []const Tag) bool {
        return self.now().tag == .name and std.mem.eql(u8, self.textOf(self.now()), word) and
            !self.next().first and std.mem.indexOfScalar(Tag, then, self.next().tag) != null;
    }

    // ---- taking ----

    pub fn take(self: *Reader) Token {
        const token = self.now();
        if (token.tag != .end) self.i += 1;
        return token;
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

    /// `one, two, three)`, after the opening bracket. The last comma may stay.
    pub fn list(self: *Reader, comptime T: type, comptime close: Tag, each: *const fn (*Reader) Error!T) Error![]const T {
        const head = self.head;
        self.head = false;
        self.deep += 1;
        defer self.head = head;
        defer self.deep -= 1;
        var out: std.ArrayList(T) = .empty;
        while (!self.eat(close)) {
            try out.append(self.arena, try each(self));
            if (!self.at(close) and !self.eat(.@",")) return self.fail("wanted , or " ++ @tagName(close));
        }
        return out.items;
    }

    /// `{`, one on each line, and `}`.
    pub fn block(self: *Reader, comptime T: type, each: *const fn (*Reader) Error!T) Error![]const T {
        const deep = self.deep;
        const head = self.head;
        self.deep = 0;
        self.head = false;
        defer self.deep = deep;
        defer self.head = head;
        const open = self.now();
        try self.need(.@"{");
        var out: std.ArrayList(T) = .empty;
        while (!self.eat(.@"}")) {
            if (self.at(.end)) return self.mistakes.fail(self.source, open.span, "this {{ is never closed", .{});
            self.start = self.i;
            try out.append(self.arena, try each(self));
            if (!self.now().first and !self.at(.@"}")) return self.fail("wanted a new line");
        }
        return out.items;
    }

    // ---- mistakes ----

    /// Says what was found instead.
    pub fn fail(self: *Reader, comptime what: []const u8) Error {
        const token = self.now();
        if (token.tag == .end) return self.mistakes.fail(self.source, self.lastSpan(), "{s}, but the file ends here", .{what});
        if (token.tag == .@";") return self.mistakes.fail(self.source, token.span, "a line ends by itself, without ;", .{});
        if (token.first and self.deep == 0 and self.i != self.start) {
            const end = self.lastSpan().to;
            return self.mistakes.fail(self.source, .{ .from = end, .to = end + 1 }, "{s}, but the line ends here", .{what});
        }
        return self.mistakes.fail(self.source, token.span, "{s}, found {s}", .{ what, self.textOf(token) });
    }

    /// The same, about everything since `from`.
    pub fn refuse(self: *Reader, from: u32, comptime what: []const u8) Error {
        return self.mistakes.fail(self.source, self.since(from), "{s}", .{what});
    }

    fn lastSpan(self: *const Reader) Span {
        return if (self.i > 0) self.before().span else self.now().span;
    }

    pub fn since(self: *const Reader, from: u32) Span {
        return .{ .from = from, .to = @max(from, self.lastSpan().to) };
    }

    /// The next one begins at the edge of the file.
    fn skipToNextItem(self: *Reader) void {
        self.deep = 0;
        self.head = false;
        while (self.now().tag != .end) {
            _ = self.take();
            const from = self.now().span.from;
            if (self.now().first and !self.at(.@"}") and (from == 0 or self.source.text[from - 1] == '\n')) return;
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
