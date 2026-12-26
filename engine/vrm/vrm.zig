//! Reads people from .vrm files, version 0.x and 1.0, and helps to write new ones. Both versions come out the same: with MToon 1.0
//! materials, hair that swings, bones that follow others, expressions, and eyes that look at something.
const std = @import("std");
const Parts = @import("people").Parts;
pub const gltf = @import("gltf.zig");
pub const vrm1 = @import("vrm1.zig");
pub const Writing = @import("writing.zig").Writing;
const Faces = @import("faces.zig").Faces;
const Meshes = @import("meshes.zig").Meshes;
const Pictures = @import("pictures.zig").Pictures;
const Skeleton = @import("skeleton.zig").Skeleton;
const materials = @import("materials.zig");
const springs = @import("springs.zig");
const gaze = @import("gaze.zig");

/// What it returns lives in `arena` and needs nothing of `file`. Both allocators must be safe to use from several threads.
pub fn read(arena: std.mem.Allocator, gpa: std.mem.Allocator, io: std.Io, file: []const u8) !Parts {
    var scratch: std.heap.ArenaAllocator = .init(gpa);
    defer scratch.deinit();

    const document: gltf.Document = try .read(scratch.allocator(), file);
    const version = try document.version();
    const skeleton: Skeleton = try .read(arena, scratch.allocator(), document, version);
    var pictures: Pictures = .{ .document = document };
    const made_of = try materials.read(arena, scratch.allocator(), document, version, &pictures);
    const meshes: Meshes = try .read(arena, scratch.allocator(), document, version, skeleton);
    const known = try Faces.read(arena, gpa, document, version, meshes, made_of.toons.len);

    return .{
        .nodes = skeleton.nodes,
        .bones = skeleton.bones,
        .followers = try skeleton.followers(arena, document),
        .looks_along = switch (version) {
            .zero => .minus_z,
            .one => .plus_z,
        },
        .gaze = gaze.read(version),

        .vertices = meshes.vertices.items,
        .indices = meshes.indices.items,
        .pieces = meshes.pieces.items,
        .joints = meshes.joints.items,
        .materials = made_of.toons,
        .scans = made_of.scans,
        .textures = try pictures.make(arena, gpa, io),

        .faces = known.faces,
        .people = known.people,
        .springs = try springs.read(arena, scratch.allocator(), document, version, skeleton),
    };
}
