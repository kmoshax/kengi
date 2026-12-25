//! One font file: which letter stands for which sign, how wide it is, and what it looks like. These are OpenType files with the curves
//! of TrueType, which can be drawn as they are.
const std = @import("std");
const Bytes = @import("bytes.zig").Bytes;
const Rules = @import("rules.zig").Rules;
const path = @import("path.zig");
const Pen = path.Pen;
const Point = path.Point;

pub const Font = struct {
    /// How many units are as long as the size of the font.
    units: f32,
    /// How far letters reach above and below the line, and how high an H is, in units.
    above: f32,
    below: f32,
    capital: f32,
    letter_count: u16,

    outlines: Bytes,
    places: Bytes,
    has_long_places: bool,
    widths: Bytes,
    width_count: u16,
    signs: Signs,
    rules: Rules,

    /// The font reads from `file` as long as it lives.
    pub fn read(file: []const u8) !Font {
        const all: Bytes = .{ .all = file };
        const head = find(all, "head") orelse return error.NotAFont;
        const lines = find(all, "hhea") orelse return error.NotAFont;
        const about = find(all, "OS/2") orelse return error.NotAFont;
        const numbers = find(all, "maxp") orelse return error.NotAFont;
        const units = head.number(18);
        if (units == 0) return error.NotAFont;

        return .{
            .units = @floatFromInt(units),
            .above = @floatFromInt(lines.signed(4)),
            .below = @floatFromInt(-@as(i32, lines.signed(6))),
            .capital = @floatFromInt(about.signed(88)),
            .letter_count = numbers.number(4),
            .outlines = find(all, "glyf") orelse return error.OtherCurves,
            .places = find(all, "loca") orelse return error.NotAFont,
            .has_long_places = head.number(50) == 1,
            .widths = find(all, "hmtx") orelse return error.NotAFont,
            .width_count = lines.number(34),
            .signs = try .read(find(all, "cmap") orelse return error.NotAFont),
            .rules = try .read(find(all, "GSUB") orelse .{}, find(all, "GPOS") orelse .{}, find(all, "GDEF") orelse .{}),
        };
    }

    /// 0 when the font does not have it.
    pub fn letterOf(self: *const Font, sign: u21) u16 {
        return self.signs.letterOf(sign);
    }

    /// How far the next letter is from this one.
    pub fn width(self: *const Font, letter: u16) i32 {
        const known = @min(letter, self.width_count -| 1);
        return self.widths.number(@as(usize, known) * 4);
    }

    /// Draws the letter, in units. The line is at height 0.
    pub fn draw(self: *const Font, letter: u16, pen: *Pen) void {
        self.drawMoved(letter, pen, .{}, 0);
        pen.close();
    }

    fn drawMoved(self: *const Font, letter: u16, pen: *Pen, moved: Moved, depth: u32) void {
        const outline = self.outlineOf(letter);
        if (outline.isEmpty() or depth > 6) return;

        const round_count = outline.signed(0);
        if (round_count >= 0) drawRounds(outline, @intCast(round_count), pen, moved) else self.drawParts(outline, pen, moved, depth);
    }

    fn outlineOf(self: *const Font, letter: u16) Bytes {
        if (letter >= self.letter_count) return .{};
        const begin = self.placeOf(letter);
        const end = self.placeOf(@as(usize, letter) + 1);
        return if (end > begin) self.outlines.from(begin) else .{};
    }

    fn placeOf(self: *const Font, letter: usize) usize {
        return if (self.has_long_places) self.places.long(letter * 4) else @as(usize, self.places.number(letter * 2)) * 2;
    }

    /// A letter that is put together from others, such as one with an accent.
    fn drawParts(self: *const Font, outline: Bytes, pen: *Pen, moved: Moved, depth: u32) void {
        const Flags = packed struct(u16) { wide: bool, is_place: bool, _: u1, scale: bool, _2: u1, more: bool, two_scales: bool, four_scales: bool, _3: u8 };
        var at: usize = 10;
        while (true) {
            const flags: Flags = @bitCast(outline.number(at));
            const letter = outline.number(at + 2);
            at += 4;

            var part: Moved = .{};
            if (flags.wide) {
                part.by = .{ @floatFromInt(outline.signed(at)), @floatFromInt(outline.signed(at + 2)) };
                at += 4;
            } else {
                part.by = .{ @floatFromInt(@as(i8, @bitCast(outline.byte(at)))), @floatFromInt(@as(i8, @bitCast(outline.byte(at + 1)))) };
                at += 2;
            }
            if (!flags.is_place) part.by = .{ 0, 0 };

            const scale_count: usize = if (flags.scale) 1 else if (flags.two_scales) 2 else if (flags.four_scales) 4 else 0;
            var scales: [4]f32 = undefined;
            for (scales[0..scale_count], 0..) |*scale, i| scale.* = @as(f32, @floatFromInt(outline.signed(at + i * 2))) / 16384;
            at += scale_count * 2;
            switch (scale_count) {
                1 => part.turn = .{ scales[0], 0, 0, scales[0] },
                2 => part.turn = .{ scales[0], 0, 0, scales[1] },
                4 => part.turn = scales,
                else => {},
            }

            self.drawMoved(letter, pen, part.then(moved), depth + 1);
            if (!flags.more) return;
        }
    }
};

/// Turned and made larger by `turn`, then moved.
const Moved = struct {
    turn: [4]f32 = .{ 1, 0, 0, 1 },
    by: Point = .{ 0, 0 },

    fn of(self: Moved, point: Point) Point {
        return .{
            self.turn[0] * point[0] + self.turn[2] * point[1] + self.by[0],
            self.turn[1] * point[0] + self.turn[3] * point[1] + self.by[1],
        };
    }

    fn then(self: Moved, next: Moved) Moved {
        const x = (Moved{ .turn = next.turn }).of(.{ self.turn[0], self.turn[1] });
        const y = (Moved{ .turn = next.turn }).of(.{ self.turn[2], self.turn[3] });
        return .{ .turn = .{ x[0], x[1], y[0], y[1] }, .by = next.of(self.by) };
    }
};

/// The rounds of one letter. Points are on the line or beside it, and between two beside it there is always one on it that is not written.
fn drawRounds(outline: Bytes, round_count: usize, pen: *Pen, moved: Moved) void {
    if (round_count == 0) return;
    const ends = outline.from(10);
    const point_count = @as(usize, ends.number((round_count - 1) * 2)) + 1;
    var points: Points = .init(ends.from(round_count * 2), point_count);

    var first: usize = 0;
    for (0..round_count) |round| {
        const end = @as(usize, ends.number(round * 2)) + 1;
        if (end <= first or end > point_count) return;
        drawRound(&points, end - first, pen, moved);
        first = end;
    }
}

fn drawRound(points: *Points, count: usize, pen: *Pen, moved: Moved) void {
    const first = points.next(moved);
    var last = first;
    var is_begun = first.is_on;
    if (is_begun) pen.move(first.at);

    for (1..count) |_| {
        const point = points.next(moved);
        if (!is_begun) {
            // It begins beside the line, so the round is closed over that point at the end.
            pen.move(if (point.is_on) point.at else middle(first.at, point.at));
            is_begun = true;
        } else if (last.is_on) {
            if (point.is_on) pen.line(point.at);
        } else {
            pen.curve(last.at, if (point.is_on) point.at else middle(last.at, point.at));
        }
        last = point;
    }
    if (!is_begun) return;

    if (!last.is_on and count > 1) pen.curve(last.at, if (first.is_on) first.at else middle(last.at, first.at));
    if (!first.is_on) pen.curve(first.at, pen.first);
    pen.close();
}

fn middle(a: Point, b: Point) Point {
    return .{ (a[0] + b[0]) / 2, (a[1] + b[1]) / 2 };
}

/// The points of a letter lie in three rows: what they are, their steps to the right, and their steps up.
const Points = struct {
    flags: Row,
    right: Bytes,
    up: Bytes,
    right_at: usize = 0,
    up_at: usize = 0,
    x: i32 = 0,
    y: i32 = 0,

    const Flags = packed struct(u8) { is_on: bool, short_right: bool, short_up: bool, repeats: bool, right_bit: bool, up_bit: bool, _: u2 };

    /// A flag may stand for several points.
    const Row = struct {
        bytes: Bytes,
        at: usize = 0,
        flags: Flags = @bitCast(@as(u8, 0)),
        times: u8 = 0,

        fn next(self: *Row) Flags {
            if (self.times > 0) {
                self.times -= 1;
                return self.flags;
            }
            self.flags = @bitCast(self.bytes.byte(self.at));
            self.at += 1;
            if (self.flags.repeats) {
                self.times = self.bytes.byte(self.at);
                self.at += 1;
            }
            return self.flags;
        }
    };

    fn init(after_ends: Bytes, count: usize) Points {
        const flags = after_ends.from(2 + @as(usize, after_ends.number(0)));
        var row: Row = .{ .bytes = flags };
        var right_size: usize = 0;
        for (0..count) |_| {
            const one = row.next();
            right_size += if (one.short_right) 1 else if (one.right_bit) 0 else 2;
        }
        const right = flags.from(row.at);
        return .{ .flags = .{ .bytes = flags }, .right = right, .up = right.from(right_size) };
    }

    fn next(self: *Points, moved: Moved) struct { at: Point, is_on: bool } {
        const flags = self.flags.next();
        self.x += step(self.right, &self.right_at, flags.short_right, flags.right_bit);
        self.y += step(self.up, &self.up_at, flags.short_up, flags.up_bit);
        return .{ .at = moved.of(.{ @floatFromInt(self.x), @floatFromInt(self.y) }), .is_on = flags.is_on };
    }

    /// In a short step the bit is its sign. Without one it says that there is no step.
    fn step(bytes: Bytes, at: *usize, is_short: bool, bit: bool) i32 {
        if (is_short) {
            defer at.* += 1;
            const far: i32 = bytes.byte(at.*);
            return if (bit) far else -far;
        }
        if (bit) return 0;
        defer at.* += 2;
        return bytes.signed(at.*);
    }
};

/// Which letter stands for which sign.
const Signs = struct {
    table: Bytes,
    has_all: bool,

    fn read(table: Bytes) !Signs {
        var found: ?Signs = null;
        for (0..table.number(2)) |i| {
            const part = table.followLong(4 + i * 8 + 4);
            switch (part.number(0)) {
                4 => if (found == null) {
                    found = .{ .table = part, .has_all = false };
                },
                12 => found = .{ .table = part, .has_all = true },
                else => {},
            }
        }
        return found orelse error.NoSigns;
    }

    fn letterOf(self: Signs, sign: u21) u16 {
        return if (self.has_all) self.inGroups(sign) else self.inPieces(sign);
    }

    /// Twelve bytes each: the first sign, the last one, and the letter of the first.
    fn inGroups(self: Signs, sign: u21) u16 {
        const groups = self.table.from(16);
        var low: usize = 0;
        var high: usize = self.table.long(12);
        while (low < high) {
            const at = (low + high) / 2;
            const group = groups.from(at * 12);
            if (sign < group.long(0)) high = at else if (sign > group.long(4)) low = at + 1 else return @truncate(group.long(8) + sign - group.long(0));
        }
        return 0;
    }

    /// Four rows with a number for each piece: its last sign, its first one, what to add, and where its letters are if adding is not enough.
    fn inPieces(self: Signs, sign: u21) u16 {
        if (sign > 0xffff) return 0;
        const size = self.table.number(6);
        const lasts = self.table.from(14);
        const firsts = lasts.from(@as(usize, size) + 2);
        const added = firsts.from(size);
        const further = added.from(size);

        for (0..size / 2) |i| {
            if (sign > lasts.number(i * 2)) continue;
            const first = firsts.number(i * 2);
            if (sign < first) return 0;
            const add = added.number(i * 2);
            const offset = further.number(i * 2);
            if (offset == 0) return @as(u16, @intCast(sign)) +% add;
            const letter = further.from(i * 2 + offset).number((@as(usize, sign) - first) * 2);
            return if (letter == 0) 0 else letter +% add;
        }
        return 0;
    }
};

fn find(file: Bytes, name: *const [4]u8) ?Bytes {
    for (0..file.number(4)) |i| {
        const entry = file.from(12 + i * 16);
        if (entry.all.len < 16 or !std.mem.eql(u8, entry.all[0..4], name)) continue;
        const begin = entry.long(8);
        const end = @min(@as(usize, begin) + entry.long(12), file.all.len);
        return if (begin < end) .{ .all = file.all[begin..end] } else null;
    }
    return null;
}
