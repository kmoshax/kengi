//! The same person with fewer and fewer triangles, for whoever is seen from further away. A level says how far it is off, so that
//! somebody can choose the first one whose mistakes are too small to be seen.
const std = @import("std");
const meshes = @import("meshes");
const gpu = @import("shaders");
const layout = @import("layout.zig");
const parts = @import("parts.zig");
const trying = @import("poses.zig").trying;
const Parts = parts.Parts;
const Piece = parts.Piece;

/// In metres. The first level is the file itself.
const offs = [_]f32{ 0, 0.0005, 0.0015, 0.004, 0.012, 0.035, 0.1 };
/// Every hair is drawn where a pixel is no larger than this, in metres, and else as few as are needed to look the same.
const pixel_for_all_hairs = 0.0016;
/// Fewer than this part of them are not worth drawing.
const fewest_hairs = 0.05;

pub const Level = struct {
    /// In metres.
    off: f32,
    pieces: []const Piece,
    /// The triangles of its eyes, in the list of all levels.
    wet: Span,
    /// Of the points that faces can move, it only has the first ones.
    soft_count: u32,
    /// The hairs that are left are so many times as wide.
    hair_width: f32,

    pub const Span = struct { first: u32, count: u32 };
};

pub const Leveled = struct {
    /// With all triangles of all levels. Its points are in a new order: first those that are the same for everybody, then those that are
    /// not, and then those that faces move. Among each of them those come first that are left the longest.
    parts: Parts,
    levels: []const Level,
    arms: Level,
    wet: []const layout.Wet,
    first_own: u32,
    first_soft: u32,
};

/// What becomes of a point, in the order in which they are kept.
const Fate = enum(u8) { same, own, soft };

/// `wet` are the corners of its eyes. Everything that it gives back lives in `arena`.
pub fn leveled(arena: std.mem.Allocator, gpa: std.mem.Allocator, from: Parts, wet: []const layout.Wet) !Leveled {
    var scratch: std.heap.ArenaAllocator = .init(gpa);
    defer scratch.deinit();
    var leveling: Leveling = .{ .arena = arena, .scratch = scratch.allocator(), .gpa = gpa, .from = from, .wet = wet };
    return leveling.run();
}

/// The triangles of one level, by the pieces that they belong to.
const Draft = struct { off: f32, hairs: f32, pieces: []const []const u32 };

const Leveling = struct {
    arena: std.mem.Allocator,
    scratch: std.mem.Allocator,
    gpa: std.mem.Allocator,
    from: Parts,
    wet: []const layout.Wet,

    fn run(self: *Leveling) !Leveled {
        const drafts = try self.draftAll();
        const fates = try self.fatesOfPoints();
        const lasts = try self.lastLevels(drafts);
        const new_place = try self.placesInNewOrder(fates, lasts);

        var out: Parts = self.from;
        out.vertices = try self.moved(new_place);
        const faces = try self.arena.dupe(parts.Face, self.from.faces);
        for (faces) |*face| face.moves = try self.renumbered(face.moves, new_place);
        out.faces = faces;
        const people = try self.arena.dupe(parts.Somebody, self.from.people);
        for (people) |*somebody| somebody.moves = try self.renumbered(somebody.moves, new_place);
        out.people = people;
        var indices: std.ArrayList(u32) = .empty;
        var corners: std.ArrayList(layout.Wet) = .empty;
        const levels = try self.arena.alloc(Level, drafts.len);
        for (drafts, levels, 0..) |draft, *level, number| {
            level.* = .{
                .off = draft.off,
                .pieces = try self.addPieces(draft, new_place, &indices),
                .wet = try self.addWet(draft, new_place, &corners),
                .soft_count = softIn(fates, lasts, number),
                .hair_width = if (draft.hairs > 0) 1 / draft.hairs else 0,
            };
        }
        const arms: Level = .{
            .off = 0,
            .pieces = try self.addPieces(try self.onlyArms(drafts[0]), new_place, &indices),
            .wet = .{ .first = 0, .count = 0 },
            .soft_count = 0,
            .hair_width = 0,
        };
        out.pieces = levels[0].pieces;
        out.indices = indices.items;

        const first_own: u32 = @intCast(std.mem.countScalar(Fate, fates, .same));
        const first_soft = first_own + @as(u32, @intCast(std.mem.countScalar(Fate, fates, .own)));
        return .{ .parts = out, .levels = levels, .arms = arms, .wet = corners.items, .first_own = first_own, .first_soft = first_soft };
    }

    fn fatesOfPoints(self: *Leveling) ![]const Fate {
        const fates = try self.scratch.alloc(Fate, self.from.vertices.len);
        @memset(fates, .same);
        for (self.from.people) |somebody| for (somebody.moves) |move| {
            fates[move.vertex] = .own;
        };
        for (self.from.faces) |face| for (face.moves) |move| {
            fates[move.vertex] = .soft;
        };
        return fates;
    }

    fn draftAll(self: *Leveling) ![]const Draft {
        var triangles: std.ArrayList(meshes.Triangle) = .empty;
        for (self.from.pieces, 0..) |piece, p| {
            if (!self.isThinned(piece)) continue;
            const indices = self.from.indices[piece.first..][0..piece.count];
            for (0..piece.count / 3) |t| try triangles.append(self.scratch, .{ .points = indices[t * 3 ..][0..3].*, .group = @intCast(p) });
        }
        const mesh: meshes.Mesh = .{ .poses = try trying(self.scratch, self.from), .places = try self.places(), .looks = try self.looks(), .triangles = triangles.items };
        const thinned = try meshes.thinned(self.scratch, self.gpa, mesh, offs[1..]);

        const drafts = try self.scratch.alloc(Draft, offs.len);
        for (drafts, offs, 0..) |*draft, off, number| {
            const hairs = hairsLeft(off);
            draft.* = .{ .off = off, .hairs = hairs, .pieces = try self.sorted(if (number == 0) triangles.items else thinned.levels[number - 1], hairs) };
        }
        return drafts;
    }

    /// What the bones of the arms hold, down to the fingers.
    fn onlyArms(self: *Leveling, draft: Draft) !Draft {
        const nodes = self.from.nodes;
        const in_arm = try self.scratch.alloc(bool, nodes.len);
        for (nodes, in_arm, 0..) |node, *is_in, n| {
            const begins = n == self.from.bones.get(.leftUpperArm).? or n == self.from.bones.get(.rightUpperArm).?;
            is_in.* = begins or if (node.parent) |parent| in_arm[parent] else false;
        }

        const pieces = try self.scratch.alloc([]const u32, draft.pieces.len);
        for (draft.pieces, pieces, self.from.pieces) |all, *left, piece| {
            var kept: std.ArrayList(u32) = .empty;
            if (!self.isHair(piece)) for (0..all.len / 3) |t| {
                const corners = all[t * 3 ..][0..3];
                const is_held = for (corners) |corner| {
                    if (self.shareOf(in_arm, self.from.vertices[corner], piece.first_joint) < 0.5) break false;
                } else true;
                if (is_held) try kept.appendSlice(self.scratch, corners);
            };
            left.* = kept.items;
        }
        return .{ .off = 0, .hairs = 0, .pieces = pieces };
    }

    fn shareOf(self: *const Leveling, in_arm: []const bool, vertex: gpu.Vertex, first_joint: u32) f32 {
        const joints: [4]u8 = @bitCast(vertex.joints);
        const weights: [4]u8 = @bitCast(vertex.weights);
        var sum: f32 = 0;
        for (joints, weights) |joint, weight| {
            if (in_arm[self.from.joints[first_joint + joint].node]) sum += @as(f32, @floatFromInt(weight)) / 255;
        }
        return sum;
    }

    /// Hairs are left out one by one, and what nobody but the person sees is not drawn yet.
    fn isThinned(self: *const Leveling, piece: Piece) bool {
        return piece.seen_by != .self and !self.isHair(piece);
    }

    fn isHair(self: *const Leveling, piece: Piece) bool {
        return self.from.materials[piece.material].mode.tissue == .hair;
    }

    fn places(self: *Leveling) ![]const [2]f32 {
        const out = try self.scratch.alloc([2]f32, self.from.vertices.len);
        for (self.from.vertices, out) |vertex, *place| place.* = vertex.uv;
        return out;
    }

    /// Lips, blood and dark places, and how open each place is.
    fn looks(self: *Leveling) ![]const [4]u8 {
        const out = try self.scratch.alloc([4]u8, self.from.vertices.len);
        for (self.from.vertices, out) |vertex, *look| {
            const color: [4]u8 = @bitCast(vertex.color);
            const open: [4]u8 = @bitCast(vertex.open);
            look.* = .{ color[0], color[1], color[2], open[3] };
        }
        return out;
    }

    fn hairsLeft(off: f32) f32 {
        // This level is chosen where it is off by half a pixel or less.
        const left = @min(1, pixel_for_all_hairs / @max(2 * off, 1e-6));
        return if (left < fewest_hairs) 0 else left;
    }

    /// Puts the triangles back to their pieces, and adds the hairs. A file has them in an order that is even all over the skin.
    fn sorted(self: *Leveling, triangles: []const meshes.Triangle, hairs: f32) ![]const []const u32 {
        const out = try self.scratch.alloc(std.ArrayList(u32), self.from.pieces.len);
        @memset(out, .empty);
        for (triangles) |triangle| try out[triangle.group].appendSlice(self.scratch, &triangle.points);

        const lists = try self.scratch.alloc([]const u32, out.len);
        for (lists, out, self.from.pieces) |*list, of_piece, piece| {
            const left: u32 = @intFromFloat(@as(f32, @floatFromInt(piece.count / 3)) * hairs);
            list.* = if (self.isHair(piece)) self.from.indices[piece.first..][0 .. left * 3] else of_piece.items;
        }
        return lists;
    }

    /// For each point, the last level that still needs it.
    fn lastLevels(self: *Leveling, drafts: []const Draft) ![]const u8 {
        const lasts = try self.scratch.alloc(u8, self.from.vertices.len);
        @memset(lasts, 0);
        for (drafts, 0..) |draft, number| for (draft.pieces) |piece| for (piece) |index| {
            lasts[index] = @intCast(number);
        };
        return lasts;
    }

    fn placesInNewOrder(self: *Leveling, fates: []const Fate, lasts: []const u8) ![]const u32 {
        const order = try self.scratch.alloc(u32, fates.len);
        for (order, 0..) |*point, i| point.* = @intCast(i);
        const Order = struct {
            fates: []const Fate,
            lasts: []const u8,

            fn before(known: @This(), a: u32, b: u32) bool {
                if (known.fates[a] != known.fates[b]) return @backingInt(known.fates[a]) < @backingInt(known.fates[b]);
                if (known.lasts[a] != known.lasts[b]) return known.lasts[a] > known.lasts[b];
                return a < b;
            }
        };
        std.mem.sortUnstable(u32, order, Order{ .fates = fates, .lasts = lasts }, Order.before);

        const new_place = try self.scratch.alloc(u32, order.len);
        for (order, 0..) |point, place| new_place[point] = @intCast(place);
        return new_place;
    }

    fn moved(self: *Leveling, new_place: []const u32) ![]const gpu.Vertex {
        const out = try self.arena.alloc(gpu.Vertex, new_place.len);
        for (self.from.vertices, new_place) |vertex, place| out[place] = vertex;
        return out;
    }

    fn renumbered(self: *Leveling, from: []const parts.Face.Move, new_place: []const u32) ![]const parts.Face.Move {
        const moves = try self.arena.dupe(parts.Face.Move, from);
        for (moves) |*move| move.vertex = new_place[move.vertex];
        std.mem.sortUnstable(parts.Face.Move, moves, {}, comesFirst);
        return moves;
    }

    fn comesFirst(_: void, a: parts.Face.Move, b: parts.Face.Move) bool {
        return a.vertex < b.vertex;
    }

    fn addPieces(self: *Leveling, draft: Draft, new_place: []const u32, indices: *std.ArrayList(u32)) ![]const Piece {
        var out: std.ArrayList(Piece) = .empty;
        for (self.from.pieces, draft.pieces) |piece, list| {
            if (list.len == 0) continue;
            var new = piece;
            new.first = std.math.cast(u32, indices.items.len) orelse return error.TooManyPoints;
            new.count = @intCast(list.len);
            try out.append(self.arena, new);
            for (try indices.addManyAsSlice(self.arena, list.len), list) |*index, old| index.* = new_place[old];
        }
        return out.items;
    }

    /// Whatever triangles of the eyes are left.
    fn addWet(self: *Leveling, draft: Draft, new_place: []const u32, corners: *std.ArrayList(layout.Wet)) !Level.Span {
        const first: u32 = @intCast(corners.items.len);
        var known: std.AutoHashMapUnmanaged(u32, layout.Wet) = .empty;
        for (self.wet) |corner| try known.put(self.scratch, corner.point, corner);

        for (self.from.pieces, draft.pieces) |piece, list| {
            for (0..list.len / 3) |t| {
                var triangle: [3]layout.Wet = undefined;
                const is_eye = for (&triangle, list[t * 3 ..][0..3]) |*corner, index| {
                    corner.* = known.get(index) orelse break false;
                    if (corner.material != piece.material) break false;
                    corner.point = new_place[index];
                } else true;
                if (is_eye) try corners.appendSlice(self.arena, &triangle);
            }
        }
        return .{ .first = first, .count = @as(u32, @intCast(corners.items.len)) - first };
    }

    fn softIn(fates: []const Fate, lasts: []const u8, level: usize) u32 {
        var count: u32 = 0;
        for (fates, lasts) |fate, last| count += @intFromBool(fate == .soft and last >= level);
        return count;
    }
};
