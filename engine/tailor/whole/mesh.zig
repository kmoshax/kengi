//! All points of a person, whatever they belong to.
const std = @import("std");
const bones = @import("../bones.zig");
const regions = @import("../head/regions.zig");
const strands = @import("../head/strands.zig");
const vectors = @import("../vectors.zig");
const Allocator = std.mem.Allocator;
const Piece = @import("../cloth/piece.zig").Piece;
const Point = vectors.Point;
const Stuff = @import("../cloth/piece.zig").Stuff;
const Tissue = @import("people").layout.Toon.Tissue;
const V2 = vectors.V2;
const V3 = vectors.V3;
const all = vectors.all;

pub const Vertex = struct {
    at: V3,
    normal: V3,
    place: V2,
    holds: bones.Four,
    look: [4]u8 = @splat(0),
    /// Which way most light comes from, and how much of the sky is free.
    open: [4]u8 = @splat(0),
    /// Where it goes along with the skin of the face. Clothes do not.
    bound: ?strands.Bound = null,

    pub fn moved(self: *const Vertex, moves: []const Point) V3 {
        return if (self.bound) |bound| bound.on(moves) else all(0);
    }
};

pub const Mesh = struct {
    vertices: []const Vertex,
    /// First comes the skin and all else that was scanned, then hair, and then clothes.
    skin_end: usize,
    hair_end: usize,
    parts: []const Part,

    pub const Part = struct {
        tissue: Tissue,
        /// Only cloth has one.
        stuff: ?Stuff = null,
        triangles: []const [3]u32,
    };
};
