//! What a .vrm file says about somebody who was made. Their face has the shapes of ARKit, and each material says what it is made of.
const std = @import("std");
const face_map = @import("head/face_map.zig");
const hand_map = @import("hand/hand_map.zig");
const images = @import("images");
const vrm = @import("vrm");
const Allocator = std.mem.Allocator;
const Features = @import("people").layout.Features;
const Head = @import("scans/scans.zig").Head;
const Mesh = @import("whole/mesh.zig").Mesh;
const Point = @import("vectors.zig").Point;
const Rest = @import("skeleton.zig").Rest;
const Skeleton = @import("skeleton.zig").Skeleton;
const Target = @import("whole/moving.zig").Target;
const Whole = @import("person.zig").Whole;
const gltf = vrm.gltf;
const hands = @import("scans/make_human.zig").hands;
const vectors = @import("vectors.zig");

/// The number of the node with the mesh. Those before it are the bones.
const mesh_node = Skeleton.count;

/// `shapes` are what the first targets are. The others are the faces of those who have the `features`.
pub fn write(arena: Allocator, whole: *const Whole, shapes: []const Head.Shape, features: []const Features) ![]const u8 {
    var writing: vrm.Writing = .{ .arena = arena };
    const face = try images.png.deflated(arena, whole.face, face_map.size);
    const hand = try images.png.deflated(arena, whole.hand, hand_map.size);

    return writing.done(.{
        .extensionsUsed = &.{ "KHR_mesh_quantization", "VRMC_vrm", "KENGI_tissue", "KENGI_people" },
        .extensionsRequired = &.{"KHR_mesh_quantization"},
        .scenes = &.{.{ .nodes = &.{ 0, mesh_node } }},
        .nodes = try nodesOf(arena, &whole.skeleton),
        .skins = &.{try skinOf(arena, &writing, &whole.skeleton)},
        .meshes = &.{.{ .primitives = try primitivesOf(arena, &writing, whole) }},
        .materials = try materialsOf(arena, &whole.mesh),
        .images = &.{ try writing.picture(face), try writing.picture(hand) },
        .textures = &.{ .{ .source = 0 }, .{ .source = 1 } },
        .extensions = .{
            .KENGI_people = .{ .people = try peopleOf(arena, shapes.len, features) },
            .VRMC_vrm = try personOf(arena, &whole.skeleton, shapes),
        },
    });
}

fn nodesOf(arena: Allocator, skeleton: *const Skeleton) ![]const gltf.Node {
    const nodes = try arena.alloc(gltf.Node, Skeleton.count + 1);
    for (nodes[0..Skeleton.count], &skeleton.rests) |*node, *rest| {
        const from = if (rest.parent) |parent| skeleton.rests[skeleton.number(parent)].at else vectors.all(0);
        node.* = .{
            .name = @tagName(rest.bone),
            .translation = vectors.kept(rest.at - from),
            .children = try childrenOf(arena, skeleton, rest),
        };
    }
    nodes[mesh_node] = .{ .name = "face", .mesh = 0, .skin = 0 };
    return nodes;
}

fn childrenOf(arena: Allocator, skeleton: *const Skeleton, parent: *const Rest) ![]const u32 {
    var children: std.ArrayList(u32) = .empty;
    for (&skeleton.rests, 0..) |*rest, i| if (rest.parent == parent.bone) try children.append(arena, @intCast(i));
    return children.items;
}

fn skinOf(arena: Allocator, writing: *vrm.Writing, skeleton: *const Skeleton) !gltf.Skin {
    const joints = try arena.alloc(u32, Skeleton.count);
    const inverses = try arena.alloc([16]f32, Skeleton.count);
    for (joints, inverses, &skeleton.rests, 0..) |*joint, *inverse, *rest, i| {
        joint.* = @intCast(i);
        inverse.* = rest.inverse();
    }
    return .{ .joints = joints, .inverseBindMatrices = try writing.list(inverses) };
}

/// All of them share the same points.
fn primitivesOf(arena: Allocator, writing: *vrm.Writing, whole: *const Whole) ![]const gltf.Primitive {
    const attributes = try attributesOf(arena, writing, whole);
    const targets = try targetsOf(arena, writing, whole.mesh.vertices.len, whole.targets);

    const primitives = try arena.alloc(gltf.Primitive, whole.mesh.parts.len);
    for (primitives, whole.mesh.parts, 0..) |*primitive, part, number| {
        const corners: []const u32 = @ptrCast(part.triangles);
        primitive.* = .{ .attributes = attributes, .indices = try writing.list(corners), .material = @intCast(number), .targets = targets };
    }
    return primitives;
}

fn attributesOf(arena: Allocator, writing: *vrm.Writing, whole: *const Whole) !gltf.Attributes {
    const vertices = whole.mesh.vertices;
    const positions = try arena.alloc(Point, vertices.len);
    const normals = try arena.alloc(Point, vertices.len);
    const places = try arena.alloc(vectors.Place, vertices.len);
    const joints = try arena.alloc([4]u8, vertices.len);
    const weights = try arena.alloc([4]u8, vertices.len);
    const looks = try arena.alloc([4]u8, vertices.len);
    const open = try arena.alloc([4]u8, vertices.len);
    for (vertices, 0..) |*vertex, i| {
        positions[i] = vectors.kept(vertex.at);
        normals[i] = vectors.kept(vertex.normal);
        places[i] = @as(@Vector(2, f32), @floatCast(vertex.place));
        for (&joints[i], vertex.holds.bones, vertex.holds.steps) |*joint, bone, step| {
            joint.* = if (step > 0) whole.skeleton.number(bone) else 0;
        }
        weights[i] = vertex.holds.steps;
        looks[i] = vertex.look;
        open[i] = vertex.open;
    }
    return .{
        .POSITION = try writing.list(positions),
        .NORMAL = try writing.list(normals),
        .TEXCOORD_0 = try writing.list(places),
        .JOINTS_0 = try writing.list(joints),
        .WEIGHTS_0 = try writing.shares(weights),
        ._LOOK = try writing.shares(looks),
        ._OPEN = try writing.shares(open),
    };
}

fn targetsOf(arena: Allocator, writing: *vrm.Writing, count: usize, targets: []const Target) ![]const gltf.Target {
    const known = try arena.alloc(gltf.Target, targets.len);
    for (known, targets) |*to, target| to.* = .{
        .POSITION = try writing.moves(count, target.positions.places, target.positions.steps),
        .NORMAL = try writing.moves(count, target.normals.places, target.normals.steps),
    };
    return known;
}

fn materialsOf(arena: Allocator, mesh: *const Mesh) ![]const gltf.Material {
    const materials = try arena.alloc(gltf.Material, mesh.parts.len);
    for (materials, mesh.parts) |*material, part| {
        const stuff = part.stuff orelse {
            const is_skin = part.tissue == .skin;
            material.* = .{
                .name = @tagName(part.tissue),
                .doubleSided = part.tissue == .hair,
                .extensions = .{ .KENGI_tissue = .{
                    .tissue = part.tissue,
                    .map = if (is_skin) .{ .index = 0 } else null,
                    .hands = if (is_skin) .{ .index = 1, .extensions = .{ .KHR_texture_transform = area_of_hands } } else null,
                } },
            };
            continue;
        };
        material.* = .{
            .name = if (stuff.scan) |scan| scan.name else @tagName(stuff.surface),
            .doubleSided = true,
            .extensions = .{ .KENGI_tissue = .{ .tissue = .cloth, .scan = stuff.scan, .surface = stuff.surface, .color = stuff.color } },
        };
    }
    return materials;
}

const area_of_hands: gltf.TextureArea = .{
    .offset = .{ -hands.middle / hands.size, -hands.low / hands.size },
    .scale = .{ 1.0 / hands.size, 1.0 / hands.size },
};

fn peopleOf(arena: Allocator, first: usize, features: []const Features) ![]const gltf.Somebody {
    const people = try arena.alloc(gltf.Somebody, features.len);
    for (people, features, first..) |*person, known, target| person.* = .{ .node = mesh_node, .index = @intCast(target), .features = known };
    return people;
}

fn personOf(arena: Allocator, skeleton: *const Skeleton, shapes: []const Head.Shape) !vrm.vrm1.Person {
    // An eye turns as far as it is told.
    const freely: vrm.vrm1.LookAt.Range = .{ .inputMaxValue = 40, .outputScale = 40 };
    var person: vrm.vrm1.Person = .{
        .specVersion = "1.0",
        .humanoid = .{ .humanBones = .{} },
        .lookAt = .{
            .rangeMapHorizontalInner = freely,
            .rangeMapHorizontalOuter = freely,
            .rangeMapVerticalDown = freely,
            .rangeMapVerticalUp = freely,
        },
    };
    for (&skeleton.rests, 0..) |*rest, i| try person.humanoid.humanBones.map.put(arena, @tagName(rest.bone), .{ .node = @intCast(i) });
    for (shapes, 0..) |shape, i| {
        const binds = try arena.dupe(vrm.vrm1.Expression.Bind, &.{.{ .node = mesh_node, .index = @intCast(i), .weight = 1 }});
        try person.expressions.custom.map.put(arena, shape.name, .{ .morphTargetBinds = binds });
    }
    return person;
}
