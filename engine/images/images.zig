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
pub const Size = @import("picture.zig").Size;
pub const Texture = @import("texture.zig").Texture;

pub const Mistake = std.mem.Allocator.Error || error{ NotAPicture, BrokenPng, InterlacedPng, BrokenJpeg, UnknownKindOfJpeg, PictureTooLarge };

/// A PNG or a JPEG. How the file begins says which one it is, whatever its name.
pub const read = hot.function("images.read", readWhole);

/// An eighth of it along each side. For a JPEG that takes a fraction of the time.
pub const readEighth = hot.function("images.readEighth", readSmall);

/// Without reading the picture itself.
pub fn sizeOf(file: []const u8) Mistake!Size {
    return switch (try Kind.of(file)) {
        .png => png.sizeOf(file),
        .jpeg => jpeg.sizeOf(file),
    };
}

const Kind = enum {
    png,
    jpeg,

    fn of(file: []const u8) error{NotAPicture}!Kind {
        if (std.mem.startsWith(u8, file, png.signature)) return .png;
        if (std.mem.startsWith(u8, file, jpeg.begin_mark)) return .jpeg;
        return error.NotAPicture;
    }
};

fn readWhole(gpa: std.mem.Allocator, file: []const u8) Mistake!Picture {
    return switch (try Kind.of(file)) {
        .png => png.read(gpa, file),
        .jpeg => jpeg.read(gpa, file, .whole),
    };
}

fn readSmall(gpa: std.mem.Allocator, file: []const u8) Mistake!Picture {
    if (try Kind.of(file) == .jpeg) return jpeg.read(gpa, file, .eighth);

    var picture = try png.read(gpa, file);
    for (0..std.math.log2(8)) |_| {
        const larger = picture;
        defer larger.free(gpa);
        picture = try larger.halved(gpa);
    }
    return picture;
}
