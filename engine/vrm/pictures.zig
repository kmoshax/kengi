//! The pictures that something uses, each one made ready for the GPU once.
const std = @import("std");
const images = @import("images");
const gltf = @import("gltf.zig");
const Texture = images.Texture;

const largest_side = 1024;

pub const Pictures = struct {
    document: gltf.Document,
    wanted: std.ArrayList(Wanted) = .empty,

    const Wanted = struct { image: u32, holds: Texture.Holds };

    /// The number that a picture will have, or -1 for none.
    pub fn number(self: *Pictures, scratch: std.mem.Allocator, texture: ?u32, holds: Texture.Holds) !i32 {
        const index = texture orelse return -1;
        const used = try gltf.at(self.document.description.textures, index);
        const new: Wanted = .{ .image = used.source orelse return -1, .holds = holds };

        for (self.wanted.items, 0..) |known, i| if (std.meta.eql(known, new)) return @intCast(i);
        try self.wanted.append(scratch, new);
        return @intCast(self.wanted.items.len - 1);
    }

    /// Works on all of them at the same time.
    pub fn make(self: Pictures, arena: std.mem.Allocator, gpa: std.mem.Allocator, io: std.Io) ![]const Texture {
        const results = try gpa.alloc(anyerror!Texture, self.wanted.items.len);
        defer gpa.free(results);

        var group: std.Io.Group = .init;
        defer group.cancel(io);
        for (self.wanted.items, results) |wanted, *result| group.async(io, makeInto, .{ self, arena, gpa, wanted, result });
        try group.await(io);

        const textures = try arena.alloc(Texture, results.len);
        for (results, textures) |result, *texture| texture.* = try result;
        return textures;
    }

    fn makeInto(self: Pictures, arena: std.mem.Allocator, gpa: std.mem.Allocator, wanted: Wanted, result: *anyerror!Texture) void {
        result.* = makeOne(self, arena, gpa, wanted);
    }

    fn makeOne(self: Pictures, arena: std.mem.Allocator, gpa: std.mem.Allocator, wanted: Wanted) !Texture {
        const image = try gltf.at(self.document.description.images, wanted.image);
        if (!std.mem.eql(u8, image.mimeType, "image/png")) return error.PictureIsNotPng;
        const file = try self.document.viewBytes(image.bufferView orelse return error.PictureIsNotInTheFile);

        const picture = try images.png.read(gpa, file);
        defer picture.free(gpa);
        const made: Texture = try .make(gpa, picture, wanted.holds, largest_side);
        defer gpa.free(made.bytes);

        var texture = made;
        texture.bytes = try arena.dupe(u8, made.bytes);
        return texture;
    }
};
