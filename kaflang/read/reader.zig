//! Makes a tree out of the text of a file. It knows no word of games, servers or pages.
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
    var r = Reader.init(arena, source, .{ .from = 0, .to = @intCast(source.text.len) }, mistakes) catch |e| switch (e) {
        error.Mistake => return .{ .imports = &.{}, .items = &.{} },
        error.OutOfMemory => return error.OutOfMemory,
    };
    var imports: std.ArrayList(tree.Import) = .empty;
    var list: std.ArrayList(tree.Item) = .empty;
    while (r.now().tag != .end) {
        one(&r, &imports, &list) catch |e| switch (e) {
            error.Mistake => r.skipToNextItem(),
            error.OutOfMemory => return error.OutOfMemory,
        };
    }
    return .{ .imports = imports.items, .items = list.items };
}

fn one(r: *Reader, imports: *std.ArrayList(tree.Import), list: *std.ArrayList(tree.Item)) Error!void {
    r.start = r.i;
    if (r.at(.import)) try imports.append(r.arena, try items.import(r)) else try list.append(r.arena, try items.item(r));
    if (r.now().tag != .end and !r.now().first) return r.fail("wanted a new line");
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

    pub fn now(r: *const Reader) Token {
        return r.tokens[r.i];
    }
    pub fn next(r: *const Reader) Token {
        return r.tokens[@min(r.i + 1, r.tokens.len - 1)];
    }
    pub fn before(r: *const Reader) Token {
        return r.tokens[r.i - 1];
    }
    pub fn at(r: *const Reader, tag: Tag) bool {
        return r.now().tag == tag;
    }
    pub fn atAny(r: *const Reader, comptime tags: []const Tag) bool {
        return std.mem.indexOfScalar(Tag, tags, r.now().tag) != null;
    }
    /// Like `at`, but not when a new line began.
    pub fn follows(r: *const Reader, tag: Tag) bool {
        return r.at(tag) and r.sameLine();
    }
    pub fn sameLine(r: *const Reader) bool {
        return !r.now().first or r.deep > 0;
    }
    /// Nothing stands between this and what was before it.
    pub fn touches(r: *const Reader) bool {
        return r.i > 0 and r.now().span.from == r.before().span.to;
    }
    pub fn textOf(r: *const Reader, token: Token) []const u8 {
        return r.source.cut(token.span);
    }
    /// One of the nine words that mean something only where they begin something.
    pub fn atWord(r: *const Reader, word: []const u8, comptime then: []const Tag) bool {
        return r.now().tag == .name and std.mem.eql(u8, r.textOf(r.now()), word) and
            !r.next().first and std.mem.indexOfScalar(Tag, then, r.next().tag) != null;
    }

    // ---- taking ----

    pub fn take(r: *Reader) Token {
        const token = r.now();
        if (token.tag != .end) r.i += 1;
        return token;
    }
    pub fn eat(r: *Reader, tag: Tag) bool {
        if (!r.at(tag)) return false;
        _ = r.take();
        return true;
    }
    pub fn need(r: *Reader, comptime tag: Tag) Error!void {
        if (!r.eat(tag)) return r.fail("wanted " ++ @tagName(tag));
    }
    /// Any name.
    pub fn name(r: *Reader) Error!tree.Name {
        if (r.now().tag.isWord()) return r.fail("this word belongs to the language");
        if (!r.at(.name)) return r.fail("wanted a name");
        return r.nameOf(r.take());
    }
    /// The name of a type.
    pub fn bigName(r: *Reader) Error!tree.Name {
        if (r.at(.name) and !isBig(r.textOf(r.now()))) return r.fail("a type begins with a capital letter");
        return r.name();
    }
    /// The name of anything but a type.
    pub fn smallName(r: *Reader) Error!tree.Name {
        if (r.at(.name) and isBig(r.textOf(r.now()))) return r.fail("only a type begins with a capital letter");
        return r.name();
    }
    /// After a dot, the words of the language are names like any other.
    pub fn anyName(r: *Reader) Error!tree.Name {
        if (!r.at(.name) and !r.now().tag.isWord()) return r.fail("wanted a name");
        return r.nameOf(r.take());
    }
    fn nameOf(r: *const Reader, token: Token) tree.Name {
        return .{ .text = r.textOf(token), .span = token.span };
    }

    /// `one, two, three)`, after the opening bracket. The last comma may stay.
    pub fn list(r: *Reader, comptime T: type, comptime close: Tag, each: *const fn (*Reader) Error!T) Error![]const T {
        const head = r.head;
        r.head = false;
        r.deep += 1;
        defer r.head = head;
        defer r.deep -= 1;
        var out: std.ArrayList(T) = .empty;
        while (!r.eat(close)) {
            try out.append(r.arena, try each(r));
            if (!r.at(close) and !r.eat(.@",")) return r.fail("wanted , or " ++ @tagName(close));
        }
        return out.items;
    }
    /// `{`, one on each line, and `}`.
    pub fn block(r: *Reader, comptime T: type, each: *const fn (*Reader) Error!T) Error![]const T {
        const deep = r.deep;
        const head = r.head;
        r.deep = 0;
        r.head = false;
        defer r.deep = deep;
        defer r.head = head;
        const open = r.now();
        try r.need(.@"{");
        var out: std.ArrayList(T) = .empty;
        while (!r.eat(.@"}")) {
            if (r.at(.end)) return r.mistakes.fail(r.source, open.span, "this {{ is never closed", .{});
            r.start = r.i;
            try out.append(r.arena, try each(r));
            if (!r.now().first and !r.at(.@"}")) return r.fail("wanted a new line");
        }
        return out.items;
    }

    // ---- mistakes ----

    /// Says what was found instead.
    pub fn fail(r: *Reader, comptime what: []const u8) Error {
        const token = r.now();
        if (token.tag == .end) return r.mistakes.fail(r.source, r.lastSpan(), "{s}, but the file ends here", .{what});
        if (token.tag == .@";") return r.mistakes.fail(r.source, token.span, "a line ends by itself, without ;", .{});
        if (token.first and r.deep == 0 and r.i != r.start) {
            const end = r.lastSpan().to;
            return r.mistakes.fail(r.source, .{ .from = end, .to = end + 1 }, "{s}, but the line ends here", .{what});
        }
        return r.mistakes.fail(r.source, token.span, "{s}, found {s}", .{ what, r.textOf(token) });
    }
    /// The same, about everything since `from`.
    pub fn refuse(r: *Reader, from: u32, comptime what: []const u8) Error {
        return r.mistakes.fail(r.source, r.since(from), "{s}", .{what});
    }
    fn lastSpan(r: *const Reader) Span {
        return if (r.i > 0) r.before().span else r.now().span;
    }
    pub fn since(r: *const Reader, from: u32) Span {
        return .{ .from = from, .to = @max(from, r.lastSpan().to) };
    }
    /// The next one begins at the edge of the file.
    fn skipToNextItem(r: *Reader) void {
        r.deep = 0;
        r.head = false;
        while (r.now().tag != .end) {
            _ = r.take();
            const from = r.now().span.from;
            if (r.now().first and !r.at(.@"}") and (from == 0 or r.source.text[from - 1] == '\n')) return;
        }
    }

    /// Keeps something for as long as the tree lives.
    pub fn keep(r: *const Reader, value: anytype) Error!*const @TypeOf(value) {
        const place = try r.arena.create(@TypeOf(value));
        place.* = value;
        return place;
    }
};

pub fn isBig(text: []const u8) bool {
    return std.ascii.isUpper(text[0]);
}
