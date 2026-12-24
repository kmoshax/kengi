//! What is known about letters: Latin, Greek and Cyrillic have two forms, and other scripts one.
const Range = struct { u21, u21 };

pub const Letter = struct {
    pub fn isLetter(letter: u21) bool {
        return switch (letter) {
            'a'...'z', 'A'...'Z' => true,
            0...'A' - 1, 'Z' + 1...'a' - 1, 'z' + 1...0x7f => false,
            else => !isIn(letter, &signs) and !isDigit(letter),
        };
    }
};

/// Everything beyond ASCII is a letter, except these.
const signs = [_]Range{
    .{ 0x80, 0xa9 },     .{ 0xab, 0xb4 },     .{ 0xb6, 0xb9 },       .{ 0xbb, 0xbf },     .{ 0xd7, 0xd7 },
    .{ 0xf7, 0xf7 },     .{ 0x60c, 0x60d },   .{ 0x61b, 0x61f },     .{ 0x66a, 0x66d },   .{ 0x6d4, 0x6d4 },
    .{ 0x2000, 0x2bff }, .{ 0x3000, 0x3004 }, .{ 0x3008, 0x3020 },   .{ 0xfe10, 0xfe6f }, .{ 0xff00, 0xff0f },
    .{ 0xff1a, 0xff20 }, .{ 0xfff0, 0xffff }, .{ 0x1f000, 0x1faff },
};

pub fn isDigit(letter: u21) bool {
    return switch (letter) {
        '0'...'9', 0x660...0x669, 0x6f0...0x6f9 => true,
        else => false,
    };
}

fn isIn(letter: u21, ranges: []const Range) bool {
    for (ranges) |range| if (letter >= range[0] and letter <= range[1]) return true;
    return false;
}

pub fn lowercase(letter: u21) u21 {
    return switch (letter) {
        'A'...'Z', 0xc0...0xd6, 0xd8...0xde, 0x391...0x3a1, 0x3a3...0x3a9, 0x410...0x42f => letter + 32,
        0x400...0x40f => letter + 80,
        else => letter,
    };
}

pub fn uppercase(letter: u21) u21 {
    return switch (letter) {
        'a'...'z', 0xe0...0xf6, 0xf8...0xfe, 0x3b1...0x3c1, 0x3c3...0x3c9, 0x430...0x44f => letter - 32,
        0x450...0x45f => letter - 80,
        else => letter,
    };
}
