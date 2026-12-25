//! In which direction each part of a line is read: the bidirectional algorithm of Unicode (UAX 9), without its invisible signs that put
//! one direction inside another.
const std = @import("std");

const Class = enum { left, right, arabic, number, arabic_number, plus, unit, separator, mark, neutral };

/// Even levels are read from left to right, odd ones from right to left.
pub const Level = u8;

/// Whether the first letter that has a direction is read from right to left.
pub fn beginsRight(signs: []const u21) bool {
    for (signs) |sign| switch (classOf(sign)) {
        .left => return false,
        .right, .arabic => return true,
        else => {},
    };
    return false;
}

/// `levels` has a place for each sign. No line is longer than `max_signs`.
pub const max_signs = 512;

pub fn find(signs: []const u21, is_right: bool, levels: []Level) void {
    var room: [max_signs]Class = undefined;
    const classes = room[0..signs.len];
    for (classes, signs) |*class, sign| class.* = classOf(sign);
    const own: Class = if (is_right) .right else .left;

    weigh(classes, own);
    for (0..signs.len) |i| pairUp(signs, classes, i, own);
    fillGaps(classes, own);

    const base: Level = @intFromBool(is_right);
    for (levels, classes) |*level, class| level.* = switch (class) {
        .left => if (is_right) 2 else 0,
        .right => 1,
        else => 2,
    };
    var end = signs.len;
    while (end > 0 and isSpace(signs[end - 1])) : (end -= 1) levels[end - 1] = base;
}

/// What numbers, and the signs beside them, belong to (rules W1 to W7).
fn weigh(classes: []Class, own: Class) void {
    var before = own;
    var strong = own;
    for (classes) |*class| {
        if (class.* == .mark) class.* = before;
        before = class.*;
        switch (class.*) {
            .left, .right, .arabic => strong = class.*,
            .number => if (strong == .arabic) {
                class.* = .arabic_number;
            },
            else => {},
        }
    }

    for (classes) |*class| if (class.* == .arabic) {
        class.* = .right;
    };
    for (1..@max(1, classes.len -| 1)) |i| {
        const one = classes[i - 1];
        if (one != classes[i + 1]) continue;
        const joins = (classes[i] == .plus and one == .number) or (classes[i] == .separator and (one == .number or one == .arabic_number));
        if (joins) classes[i] = one;
    }

    var i: usize = 0;
    while (i < classes.len) : (i += 1) {
        if (classes[i] != .unit) continue;
        const first = i;
        while (i < classes.len and classes[i] == .unit) i += 1;
        const is_beside = (first > 0 and classes[first - 1] == .number) or (i < classes.len and classes[i] == .number);
        @memset(classes[first..i], if (is_beside) .number else .neutral);
        if (i < classes.len) i -= 1;
    }

    strong = own;
    for (classes) |*class| switch (class.*) {
        .left, .right => strong = class.*,
        .plus, .separator => class.* = .neutral,
        .number => if (strong == .left) {
            class.* = .left;
        },
        else => {},
    };
}

/// Two brackets always look the same way: that of the line if something inside does too, and else that of what is inside if it is also
/// that of what stands before them (rule N0).
fn pairUp(signs: []const u21, classes: []Class, open: usize, own: Class) void {
    const closing = mirrored(signs[open]);
    const opens = switch (signs[open]) {
        '(', '[', '{' => classes[open] == .neutral,
        else => false,
    };
    if (!opens) return;

    var depth: usize = 0;
    const close = for (signs[open..], open..) |sign, i| {
        if (sign == signs[open]) depth += 1;
        if (sign == closing) depth -= 1;
        if (depth == 0) break i;
    } else return;

    var inside: ?Class = null;
    for (classes[open + 1 .. close]) |class| {
        if (class == .neutral) continue;
        inside = sideOf(class);
        if (inside == own) break;
    }
    const found = inside orelse return;

    var before = own;
    for (classes[0..open]) |class| if (class != .neutral) {
        before = sideOf(class);
    };
    const way = if (before == found) found else own;
    classes[open] = way;
    classes[close] = way;
}

/// Spaces and the like go with their neighbours where these agree, and else with the line (rules N1 and N2).
fn fillGaps(classes: []Class, own: Class) void {
    var i: usize = 0;
    while (i < classes.len) : (i += 1) {
        if (classes[i] != .neutral) continue;
        const first = i;
        while (i < classes.len and classes[i] == .neutral) i += 1;
        const before = if (first > 0) sideOf(classes[first - 1]) else own;
        const behind = if (i < classes.len) sideOf(classes[i]) else own;
        @memset(classes[first..i], if (before == behind) before else own);
        if (i < classes.len) i -= 1;
    }
}

fn sideOf(class: Class) Class {
    return if (class == .left) .left else .right;
}

/// The other one of a pair of brackets. What is read from right to left opens to the left.
pub fn mirrored(sign: u21) u21 {
    return switch (sign) {
        '(' => ')',
        ')' => '(',
        '[' => ']',
        ']' => '[',
        '{' => '}',
        '}' => '{',
        '<' => '>',
        '>' => '<',
        0xab => 0xbb,
        0xbb => 0xab,
        else => sign,
    };
}

pub fn isArabic(sign: u21) bool {
    return switch (sign) {
        0x600...0x6ff, 0x750...0x77f, 0x870...0x8ff, 0xfb50...0xfdff, 0xfe70...0xfeff => true,
        else => false,
    };
}

fn isSpace(sign: u21) bool {
    return sign == ' ' or sign == 0xa0 or (sign >= 0x2000 and sign <= 0x200a);
}

fn classOf(sign: u21) Class {
    return switch (sign) {
        '0'...'9', 0xb2, 0xb3, 0xb9, 0x6f0...0x6f9, 0x2070, 0x2074...0x2079, 0x2080...0x2089 => .number,
        0x660...0x669, 0x66b, 0x66c, 0x600...0x605, 0x6dd => .arabic_number,
        '+', '-', 0x2212 => .plus,
        '#', '$', '%', 0xa2...0xa5, 0xb0, 0xb1, 0x66a, 0x2030, 0x20a0...0x20cf => .unit,
        ',', '.', '/', ':', 0xa0, 0x60c => .separator,
        0x300...0x36f, 0x591...0x5bd, 0x5bf, 0x5c1, 0x5c2, 0x610...0x61a, 0x64b...0x65f, 0x670, 0x6d6...0x6dc, 0x6df...0x6e4, 0x6e7, 0x6e8 => .mark,
        0x6ea...0x6ed, 0x8d3...0x8ff => .mark,
        0x5be, 0x5c0, 0x5c3...0x5ff, 0x7c0...0x85f, 0xfb1d...0xfb4f, 0x200f => .right,
        0x606, 0x607, 0x60e, 0x60f, 0x6de, 0x6e9, 0xfd3e, 0xfd3f => .neutral,
        0x608, 0x60b, 0x60d, 0x61b...0x64a, 0x66d...0x66f, 0x671...0x6d5, 0x6e5, 0x6e6, 0x6ee, 0x6ef => .arabic,
        0x6fa...0x7bf, 0x860...0x8d2, 0xfb50...0xfd3d, 0xfd40...0xfdff, 0xfe70...0xfefe => .arabic,
        0...'"', '&'...'*', ';'...'@', '['...'`', '{'...0x9f, 0xa1, 0xa6...0xa9, 0xab...0xaf, 0xb4, 0xb6...0xb8, 0xbb...0xbf, 0xd7, 0xf7 => .neutral,
        0x2000...0x200d, 0x2010...0x202f, 0x2031...0x2064, 0x207a...0x207e, 0x208a...0x208e, 0x2100...0x2211, 0x2213...0x2bff, 0x3000...0x3004, 0xfeff => .neutral,
        else => .left,
    };
}
