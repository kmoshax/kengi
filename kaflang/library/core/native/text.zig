//! Texts are UTF-8. What is broken in them reads as the letter that stands for that.
const std = @import("std");
const crash = @import("crash.zig").crash;
const orNothing = @import("tiny.zig").orNothing;
const process = @import("process.zig");
const written = @import("letter.zig");
const List = @import("list.zig").List;

pub const Letter = written.Letter;

const Bytes = []const u8;

const spaces = " \t\r\n";

pub const Text = struct {
    start: [*]const u8 = "",
    size: Size = .{},

    const Size = packed struct(u64) { count: u62 = 0, owner: Owner = .nobody };

    /// Whose letters these are. Those that are written in the program belong to nobody.
    const Owner = enum(u2) { nobody, itself, another };

    pub fn fixed(from: Bytes) Text {
        return .{ .start = from.ptr, .size = .{ .count = @intCast(from.len) } };
    }

    /// The same letters, in memory that belongs to the text.
    pub fn of(from: Bytes) Text {
        const memory = process.space(u8, from.len);
        @memcpy(memory, from);
        return .own(memory);
    }

    /// `memory` is given back together with the text.
    pub fn own(memory: Bytes) Text {
        return .{ .start = memory.ptr, .size = .{ .count = @intCast(memory.len), .owner = .itself } };
    }

    pub fn part(from: Bytes) Text {
        return .{ .start = from.ptr, .size = .{ .count = @intCast(from.len), .owner = .another } };
    }

    pub fn slice(self: Text) Bytes {
        return self.start[0..self.size.count];
    }

    pub fn copied(self: Text) Text {
        if (self.size.owner == .nobody) return self;
        if (self.size.count > 0) process.noteCopy();
        return .of(self.slice());
    }

    pub fn drop(self: *Text) void {
        if (self.size.owner == .itself) process.giveBack(u8, self.slice());
    }

    /// Puts more letters behind these. Memory is given out in steps, so this rarely moves them.
    pub fn grow(self: *Text, more: Bytes) void {
        const length = self.size.count;
        if (self.size.owner != .itself) {
            const memory = process.space(u8, length + more.len);
            @memcpy(memory[0..length], self.slice());
            @memcpy(memory[length..], more);
            self.* = .own(memory);
            return;
        }
        const start = @intFromPtr(self.start);
        const at = @intFromPtr(more.ptr);
        const is_part = at >= start and at < start + length;

        const memory = process.more(u8, @constCast(self.slice()), length + more.len);
        const from = if (is_part) memory[at - start ..][0..more.len] else more;
        @memcpy(memory[length..], from);
        self.* = .own(memory);
    }

    pub fn lent(self: Text) Text {
        return if (self.size.owner == .nobody) self else .part(self.slice());
    }

    pub fn settle(self: *Text) void {
        if (self.size.owner == .another) self.* = self.copied();
    }

    pub fn letters(self: Text) List(u21) {
        var found: List(u21) = .empty(self.size.count);
        var going: Going = .{ .text = self.slice() };
        while (going.next()) |letter| found.append(letter);
        return found;
    }

    pub fn bytes(self: Text) List(u8) {
        return .part(self.slice());
    }

    pub fn contains(self: Text, wanted: Text) bool {
        return std.mem.indexOf(u8, self.slice(), wanted.slice()) != null;
    }

    pub fn startsWith(self: Text, wanted: Text) bool {
        return std.mem.startsWith(u8, self.slice(), wanted.slice());
    }

    pub fn endsWith(self: Text, wanted: Text) bool {
        return std.mem.endsWith(u8, self.slice(), wanted.slice());
    }

    pub fn words(self: Text) List(Text) {
        var found: List(Text) = .{};
        var parts = std.mem.tokenizeAny(u8, self.slice(), spaces);
        while (parts.next()) |word| found.append(.part(word));
        return found;
    }

    pub noinline fn cut(self: Text, sign: Text) ?struct { Text, Text } {
        if (sign.size.count == 0) crash("a text is cut at something");
        const before, const behind = std.mem.cut(u8, self.slice(), sign.slice()) orelse return null;
        return .{ .part(before), .part(behind) };
    }

    pub fn without(self: Text, start: Text, end: Text) ?Text {
        const behind = std.mem.cutPrefix(u8, self.slice(), start.slice()) orelse return null;
        return .part(std.mem.cutSuffix(u8, behind, end.slice()) orelse return null);
    }

    /// Not put into its caller, whose line would be lost when this stops the program.
    pub noinline fn split(self: Text, between: Text) List(Text) {
        var found: List(Text) = .{};
        if (between.size.count == 0) crash("a text is split at something");
        var parts = std.mem.splitSequence(u8, self.slice(), between.slice());
        while (parts.next()) |one| found.append(.part(one));
        return found;
    }

    pub noinline fn replaced(self: Text, part_: Text, by: Text) Text {
        if (part_.size.count == 0) crash("something is replaced, and not nothing");
        const scratch = process.beginText();
        var parts = std.mem.splitSequence(u8, self.slice(), part_.slice());
        scratch.writeAll(parts.first()) catch @panic("there is no memory left");
        while (parts.next()) |after| {
            scratch.writeAll(by.slice()) catch @panic("there is no memory left");
            scratch.writeAll(after) catch @panic("there is no memory left");
        }
        return process.endText();
    }

    pub fn trimmed(self: Text) Text {
        return .part(std.mem.trim(u8, self.slice(), spaces));
    }

    pub fn lowercased(self: Text) Text {
        return self.changed(written.lowercase);
    }

    pub fn uppercased(self: Text) Text {
        return self.changed(written.uppercase);
    }

    fn changed(self: Text, comptime change: fn (u21) u21) Text {
        const scratch = process.beginText();
        var going: Going = .{ .text = self.slice() };
        while (going.next()) |letter| {
            var encoded: [4]u8 = undefined;
            const length = std.unicode.utf8Encode(change(letter), &encoded) catch unreachable;
            scratch.writeAll(encoded[0..length]) catch @panic("there is no memory left");
        }
        return process.endText();
    }

    pub fn toInt(self: Text) ?i64 {
        return std.fmt.parseInt(i64, self.slice(), 10) catch null;
    }

    pub fn toFloat(self: Text) ?f64 {
        return orNothing(std.fmt.parseFloat(f64, self.slice()) catch return null);
    }
};

const Going = struct {
    text: Bytes,
    at: usize = 0,

    fn next(self: *Going) ?u21 {
        if (self.at == self.text.len) return null;
        const rest = self.text[self.at..];
        const length = std.unicode.utf8ByteSequenceLength(rest[0]) catch return self.broken();
        if (length > rest.len) return self.broken();
        const letter = std.unicode.utf8Decode(rest[0..length]) catch return self.broken();
        self.at += length;
        return letter;
    }

    fn broken(self: *Going) u21 {
        self.at += 1;
        return std.unicode.replacement_character;
    }
};
