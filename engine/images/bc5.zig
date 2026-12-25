//! Packs two numbers for each pixel, red and green, and forgets the others. Each has 8 bytes for a square of 4 by 4 pixels: the
//! largest and the smallest number there, and how far between them each pixel is.
const hot = @import("hot");
const Picture = @import("picture.zig").Picture;
const squares = @import("squares.zig");

const Numbers = [16]u8;
const steps = 7;

pub const pack = hot.function("bc5.pack", packNow);

fn packNow(picture: Picture, out: []u8) void {
    squares.packAll(picture, out, packSquare);
}

fn packSquare(square: squares.Square) [squares.bytes]u8 {
    var numbers: [2]Numbers = undefined;
    for (square, 0..) |pixel, i| {
        numbers[0][i] = pixel[0];
        numbers[1][i] = pixel[1];
    }
    return @bitCast([2]u64{ packNumbers(numbers[0]), packNumbers(numbers[1]) });
}

fn packNumbers(numbers: Numbers) u64 {
    const all: @Vector(16, u8) = numbers;
    const most = @reduce(.Max, all);
    const least = @reduce(.Min, all);
    var bits: u64 = @as(u64, least) << 8 | most;
    if (most == least) return bits;

    const range = @as(u32, most) - least;
    for (numbers, 0..) |number, i| {
        const step = ((@as(u32, most) - number) * steps + range / 2) / range;
        bits |= @as(u64, placeOf(step)) << @intCast(16 + i * 3);
    }
    return bits;
}

/// The two ends come first, and then what is between them.
fn placeOf(step: u32) u3 {
    return switch (step) {
        0 => 0,
        steps => 1,
        else => @intCast(step + 1),
    };
}
