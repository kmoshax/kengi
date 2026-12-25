//! Pictures: reading and writing them, and making them ready for the GPU.
const std = @import("std");
const hot = @import("hot");

pub const png = @import("png.zig");
pub const jpeg = @import("jpeg.zig");
pub const bc7 = @import("bc7.zig");
pub const bc5 = @import("bc5.zig");
pub const exact = @import("exact.zig");
pub const packedSize = @import("squares.zig").packedSize;
pub const Picture = @import("picture.zig").Picture;
pub const Texture = @import("texture.zig").Texture;

pub const Mistake = std.mem.Allocator.Error || error{ NotAPicture, BrokenPng, InterlacedPng, BrokenJpeg, UnknownKindOfJpeg, PictureTooLarge };

/// A PNG or a JPEG. How the file begins says which one it is, whatever its name.
pub const read = hot.function("images.read", readNow);

fn readNow(gpa: std.mem.Allocator, file: []const u8) Mistake!Picture {
    return png.read(gpa, file) catch |reason| switch (reason) {
        error.EndOfStream, error.ReadFailed => error.BrokenPng,
        error.NotAPng => jpeg.read(gpa, file) catch |other| switch (other) {
            error.NotAJpeg => error.NotAPicture,
            else => |known| known,
        },
        else => |known| known,
    };
}
