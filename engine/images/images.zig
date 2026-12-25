//! Pictures: reading and writing them, and making them ready for the GPU.
const std = @import("std");

pub const png = @import("png.zig");
pub const jpeg = @import("jpeg.zig");
pub const bc7 = @import("bc7.zig");
pub const bc5 = @import("bc5.zig");
pub const packedSize = @import("squares.zig").packedSize;
pub const Picture = @import("picture.zig").Picture;
pub const Texture = @import("texture.zig").Texture;

/// A PNG or a JPEG. How the file begins says which one it is, whatever its name.
pub fn read(gpa: std.mem.Allocator, file: []const u8) !Picture {
    return png.read(gpa, file) catch |reason| switch (reason) {
        error.NotAPng => jpeg.read(gpa, file) catch |other| return if (other == error.NotAJpeg) error.NotAPicture else other,
        else => reason,
    };
}
