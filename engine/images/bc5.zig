//! Packs two numbers for each pixel, red and green, and forgets the others. Each has 8 bytes for a square of 4 by 4 pixels: the
//! largest and the smallest number there, and how far between them each pixel is.
const std = @import("std");
const hot = @import("hot");
const Picture = @import("picture.zig").Picture;
const squares = @import("squares.zig");

const Numbers = @Vector(16, u8);
const Row = @Vector(16, f32);
const steps = 7;

pub const pack = hot.function("bc5.pack", packNow);

fn packNow(picture: Picture, out: []u8) void {
    squares.packAll(picture, out, packSquare);
}

fn packSquare(square: squares.Square) [squares.bytes]u8 {
    const numbers = std.simd.deinterlace(4, @as(@Vector(64, u8), @bitCast(square)));
    return @bitCast([2]u64{ packNumbers(numbers[0]), packNumbers(numbers[1]) });
}

fn packNumbers(numbers: Numbers) u64 {
    const most = @reduce(.Max, numbers);
    const least = @reduce(.Min, numbers);
    const ends = @as(u64, least) << 8 | most;
    if (most == least) return ends;

    // Whole numbers this small are exact, and so is what is left of them without the part behind the point.
    const range: f32 = @floatFromInt(most - least);
    const below: Row = @floatFromInt(all(most) - numbers);
    const step: Numbers = @intFromFloat((below * all32(steps) + all32(@floor(range / 2))) / all32(range));

    // The two ends come first, and then what is between them.
    const between = @select(u8, step == all(steps), all(1), step + all(1));
    const place = @select(u8, step == all(0), all(0), between);
    const shifts = std.simd.iota(u6, 16) * @as(@Vector(16, u6), @splat(3));
    return ends | @reduce(.Or, @as(@Vector(16, u64), place) << shifts) << 16;
}

fn all(number: u8) Numbers {
    return @splat(number);
}

fn all32(number: f32) Row {
    return @splat(number);
}
