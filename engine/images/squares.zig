//! GPUs read pictures in squares of 4 by 4 pixels, each packed into 16 bytes.
const Picture = @import("picture.zig").Picture;

pub const side = 4;
pub const bytes = 16;

pub const Square = [side * side][4]u8;

pub fn packedSize(width: u32, height: u32) usize {
    return along(width) * along(height) * bytes;
}

fn along(length: u32) usize {
    return (length + side - 1) / side;
}

pub fn packAll(picture: Picture, out: []u8, comptime packOne: fn (Square) [bytes]u8) void {
    const across = along(picture.width);
    for (0..along(picture.height)) |row| for (0..across) |column| {
        const square = squareAt(picture, @intCast(column * side), @intCast(row * side));
        out[(row * across + column) * bytes ..][0..bytes].* = packOne(square);
    };
}

fn squareAt(picture: Picture, x: u32, y: u32) Square {
    var square: Square = undefined;
    for (&square, 0..) |*pixel, i| pixel.* = picture.at(x + @as(u32, @intCast(i % side)), y + @as(u32, @intCast(i / side)));
    return square;
}
