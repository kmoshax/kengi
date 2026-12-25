//! Texts are UTF-8. What is broken in them reads as the letter that stands for that.
const std = @import("std");
const crash = @import("crash.zig").crash;
const process = @import("process.zig");
const letters_ = @import("letter.zig");
const List = @import("list.zig").List;

pub const Letter = letters_.Letter;

const Bytes = []const u8;

pub const Text = struct {
    pub fn letters(self: Bytes) List(u21) {
        var found: List(u21) = .{ .items = process.space(u21, self.len)[0..0], .capacity = self.len };
        var going: Going = .{ .text = self };
        while (going.next()) |letter| found.append(letter);
        return found;
    }

    /// Whoever changes them makes a copy first.
    pub fn bytes(self: Bytes) List(u8) {
        return .view(self);
    }

    pub fn contains(self: Bytes, wanted: Bytes) bool {
        return std.mem.indexOf(u8, self, wanted) != null;
    }

    pub fn startsWith(self: Bytes, wanted: Bytes) bool {
        return std.mem.startsWith(u8, self, wanted);
    }

    pub fn endsWith(self: Bytes, wanted: Bytes) bool {
        return std.mem.endsWith(u8, self, wanted);
    }

    pub fn words(self: Bytes) List(Bytes) {
        var found: List(Bytes) = .{};
        var going: Going = .{ .text = self };
        var start: ?usize = null;
        while (true) {
            const at = going.at;
            const letter = going.next();
            const is_inside = letter != null and (Letter.isLetter(letter.?) or letters_.isDigit(letter.?));
            if (is_inside) {
                if (start == null) start = at;
                continue;
            }
            if (start) |from| found.append(self[from..at]);
            start = null;
            if (letter == null) return found;
        }
    }

    /// Not put into its caller, whose line would be lost when this stops the program.
    pub noinline fn split(self: Bytes, between: Bytes) List(Bytes) {
        var found: List(Bytes) = .{};
        if (between.len == 0) crash("a text is split at something");
        var parts = std.mem.splitSequence(u8, self, between);
        while (parts.next()) |part| found.append(part);
        return found;
    }

    pub fn trimmed(self: Bytes) Bytes {
        return std.mem.trim(u8, self, " \t\r\n");
    }

    pub fn lowercased(self: Bytes) Bytes {
        return changed(self, letters_.lowercase);
    }

    pub fn uppercased(self: Bytes) Bytes {
        return changed(self, letters_.uppercase);
    }

    fn changed(self: Bytes, change: fn (u21) u21) Bytes {
        // A letter and its other form are equally long, as far as `letter.zig` knows them.
        var writer: std.Io.Writer.Allocating = std.Io.Writer.Allocating.initCapacity(process.memory, self.len) catch @panic("there is no memory left");
        var going: Going = .{ .text = self };
        while (going.next()) |letter| {
            var encoded: [4]u8 = undefined;
            const length = std.unicode.utf8Encode(change(letter), &encoded) catch unreachable;
            writer.writer.writeAll(encoded[0..length]) catch @panic("there is no memory left");
        }
        return writer.written();
    }

    pub fn toInt(self: Bytes) ?i64 {
        return std.fmt.parseInt(i64, self, 10) catch null;
    }

    pub fn toFloat(self: Bytes) ?f64 {
        return std.fmt.parseFloat(f64, self) catch null;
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
