//! Puts the letters of a line of text in their places, in any mix of languages that the fonts have.
const std = @import("std");
const direction = @import("direction.zig");
const rules = @import("rules.zig");
const Font = @import("font.zig").Font;
const Letter = rules.Letter;
const Level = direction.Level;

pub const max_letters = direction.max_signs;

/// One letter, and where it begins. The size of the font is 1.
pub const Placed = struct { font: u8, letter: u16, at: [2]f32 };

pub const Line = struct {
    room: [max_letters]Placed = undefined,
    count: usize = 0,
    width: f32 = 0,
    /// Some letters touch, so none may be moved away from another.
    is_joined: bool = false,

    pub fn letters(self: *const Line) []const Placed {
        return self.room[0..self.count];
    }

    /// Letters that the `wanted` font does not have come from the first one that has them. What is too long for one line is left out.
    pub fn set(self: *Line, fonts: []const Font, wanted: u8, text: []const u8) void {
        self.count = 0;
        self.width = 0;
        self.is_joined = false;

        var signs: [max_letters]u21 = undefined;
        const line = signs[0..read(text, &signs)];
        var level_room: [max_letters]Level = undefined;
        const levels = level_room[0..line.len];
        direction.find(line, direction.beginsRight(line), levels);

        var stretch_room: [max_stretches]Stretch = undefined;
        const stretches = stretch_room[0..divide(fonts, wanted, line, levels, &stretch_room)];
        putInOrder(stretches);
        for (stretches) |stretch| self.add(&fonts[stretch.font], stretch, line[stretch.first..stretch.end]);
    }

    fn add(self: *Line, font: *const Font, stretch: Stretch, signs: []const u21) void {
        var letter_room: [max_letters]Letter = undefined;
        var run: rules.Run = .{ .room = &letter_room };
        fill(&run, font, stretch, signs);
        if (stretch.script == .arabic) self.is_joined = true;

        font.rules.replace(&run, stretch.script);
        for (run.letters()) |*letter| letter.width = font.width(letter.letter);
        font.rules.arrange(&run, stretch.script);

        var whole: i32 = 0;
        for (run.letters()) |*letter| {
            if (letter.kind == .mark) letter.width = 0;
            whole += letter.width;
        }

        const is_right = stretch.level % 2 == 1;
        var pen: i32 = if (is_right) whole else 0;
        var places: [max_letters][2]i32 = undefined;
        for (run.letters(), 0..) |letter, i| {
            if (is_right) pen -= letter.width;
            const from: [2]i32 = if (letter.sits_on) |under| places[under] else .{ pen, 0 };
            places[i] = .{ from[0] + letter.moved[0], from[1] + letter.moved[1] };
            if (!is_right) pen += letter.width;

            if (self.count == self.room.len) break;
            const x: f32 = @floatFromInt(places[i][0]);
            const y: f32 = @floatFromInt(places[i][1]);
            self.room[self.count] = .{ .font = stretch.font, .letter = letter.letter, .at = .{ self.width + x / font.units, y / font.units } };
            self.count += 1;
        }
        self.width += @as(f32, @floatFromInt(whole)) / font.units;
    }
};

/// Neighbours that are read in the same direction and come from the same font.
const Stretch = struct { first: usize, end: usize, level: Level, font: u8, script: rules.Script };
const max_stretches = 128;

fn divide(fonts: []const Font, wanted: u8, signs: []const u21, levels: []const Level, stretches: *[max_stretches]Stretch) usize {
    var count: usize = 0;
    for (signs, levels, 0..) |sign, level, i| {
        const last: ?*Stretch = if (count > 0) &stretches[count - 1] else null;
        const goes_along = isInvisible(sign) or isMark(sign);
        const font = if (last != null and goes_along) last.?.font else fontFor(fonts, wanted, sign);
        const script: rules.Script = if (direction.isArabic(sign)) .arabic else if (last != null and goes_along) last.?.script else .other;

        if (last) |known| if (known.level == level and known.font == font and known.script == script) {
            known.end = i + 1;
            continue;
        };
        if (count == stretches.len) return count;
        stretches[count] = .{ .first = i, .end = i + 1, .level = level, .font = font, .script = script };
        count += 1;
    }
    return count;
}

fn fontFor(fonts: []const Font, wanted: u8, sign: u21) u8 {
    if (fonts[wanted].letterOf(sign) != 0) return wanted;
    for (fonts, 0..) |*font, number| if (font.letterOf(sign) != 0) return @intCast(number);
    return wanted;
}

/// From left to right, as they are seen (rule L2 of UAX 9).
fn putInOrder(stretches: []Stretch) void {
    var highest: Level = 0;
    for (stretches) |stretch| highest = @max(highest, stretch.level);

    var level = highest;
    while (level > 0) : (level -= 1) {
        var i: usize = 0;
        while (i < stretches.len) : (i += 1) {
            const first = i;
            while (i < stretches.len and stretches[i].level >= level) i += 1;
            std.mem.reverse(Stretch, stretches[first..i]);
        }
    }
}

/// The letters for these signs before any rule, and how each is joined to its neighbours.
fn fill(run: *rules.Run, font: *const Font, stretch: Stretch, signs: []const u21) void {
    var before: ?usize = null;
    var is_joined = false;
    for (signs, 0..) |sign, i| {
        const is_right = stretch.level % 2 == 1;
        const letter = font.letterOf(if (is_right) direction.mirrored(sign) else sign);
        const kind = font.rules.kindOf(letter);

        const is_seen = !isInvisible(sign);
        const place = run.count;
        if (is_seen) {
            run.room[place] = .{ .letter = letter, .kind = kind };
            run.count += 1;
            if (sign == doubled) putUnderVowels(run, signs[0..i]);
        }
        if (stretch.script != .arabic or kind == .mark or isMark(sign)) continue;

        const joins = if (joinsAlways(sign)) .{ true, true } else both: {
            const known = font.rules.joins(letter);
            break :both .{ known.before, known.after };
        };
        const joins_before = is_joined and joins[0];
        if (joins_before) if (before) |last| {
            const form = &run.room[last].form;
            form.* = if (form.* == .end) .middle else .beginning;
        };
        if (is_seen) {
            run.room[place].form = if (joins_before) .end else .alone;
            before = place;
        } else before = null;
        is_joined = joins[1];
    }
}

/// The mark for a letter that is spoken twice. It may be written after the vowels on that letter, but they sit on it.
const doubled = 0x651;

fn putUnderVowels(run: *rules.Run, before: []const u21) void {
    var place = run.count - 1;
    var left = before.len;
    while (left > 0 and place > 0 and before[left - 1] >= 0x64b and before[left - 1] <= 0x652 and before[left - 1] != doubled) {
        std.mem.swap(Letter, &run.room[place], &run.room[place - 1]);
        place -= 1;
        left -= 1;
    }
}

/// The long line that stretches words, and the invisible sign that asks for a joined form.
fn joinsAlways(sign: u21) bool {
    return sign == 0x640 or sign == 0x200d;
}

fn isInvisible(sign: u21) bool {
    return switch (sign) {
        0x200b...0x200f, 0x202a...0x202e, 0x2060...0x2069, 0xfe00...0xfe0f, 0xfeff => true,
        else => false,
    };
}

fn isMark(sign: u21) bool {
    return switch (sign) {
        0x300...0x36f, 0x610...0x61a, 0x64b...0x65f, 0x670, 0x6d6...0x6dc, 0x6df...0x6e4, 0x6e7, 0x6e8, 0x6ea...0x6ed, 0x8d3...0x8ff => true,
        else => false,
    };
}

fn read(text: []const u8, signs: *[max_letters]u21) usize {
    const unreadable = 0xfffd;
    var count: usize = 0;
    var at: usize = 0;
    while (at < text.len and count < signs.len) : (count += 1) {
        const size = std.unicode.utf8ByteSequenceLength(text[at]) catch 1;
        const end = @min(at + size, text.len);
        signs[count] = std.unicode.utf8Decode(text[at..end]) catch unreadable;
        at = end;
    }
    return count;
}
