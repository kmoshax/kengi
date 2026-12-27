//! Reads the body of MakeHuman: a mesh with a small cube around each joint, and the weights that say which bones hold each point. Both files
//! say themselves that they are CC0.
const std = @import("std");
const hot = @import("hot");
const bones = @import("../bones.zig");
const obj = @import("obj.zig");
const vectors = @import("../vectors.zig");
const Allocator = std.mem.Allocator;
const Bone = bones.Bone;
const Holds = bones.Holds;
const Joints = bones.Joints;
const Place = vectors.Place;
const Point = vectors.Point;
const V3 = vectors.V3;

pub const mesh_file = "base.obj";
pub const weights_file = "weights.game_engine.json";

/// So many of its units are one metre. Its feet are below zero.
const metre = 10;
/// Its picture covers so many times as much skin as the one of a face, and begins beside it.
const picture = .{ .size = 6.5, .begin = 2 };

/// Both hands lie mirrored on it, and the left one is so far to the right of `middle` and up from `low`. The right one lies a little higher.
pub const hands = .{
    .middle = 0.562205 * picture.size + picture.begin,
    .low = 0.0105 * picture.size + picture.begin,
    .size = 0.201 * picture.size,
};
const right_hand = .{ .from = 0.36, .to = 0.5622, .below = 0.2, .higher = 0.000485 };

/// A point on a nail, how far ahead and aside of it the middle of the nail is, and its size. All in metres.
pub const Nail = struct { point: u32, ahead: f64, aside: f64, long: f64, wide: f64 };

/// From the thumb to the little finger.
pub const nails: std.EnumArray(bones.Side, [5]Nail) = .init(.{ .left = nailsOf(.left), .right = nailsOf(.right) });

fn nailsOf(comptime side: bones.Side) [5]Nail {
    const points = switch (side) {
        .left => .{ 9444, 8746, 8939, 9130, 9320 },
        .right => .{ 2776, 2078, 2271, 2462, 2652 },
    };
    const aside = if (side == .left) 1 else -1;
    return .{
        .{ .point = points[0], .ahead = 0, .aside = aside * -0.0010, .long = 0.0135, .wide = 0.0095 },
        .{ .point = points[1], .ahead = 0, .aside = 0, .long = 0.0135, .wide = 0.0085 },
        .{ .point = points[2], .ahead = -0.0010, .aside = aside * 0.0006, .long = 0.0135, .wide = 0.0085 },
        .{ .point = points[3], .ahead = -0.0008, .aside = aside * -0.0007, .long = 0.0130, .wide = 0.0080 },
        .{ .point = points[4], .ahead = 0, .aside = aside * -0.0008, .long = 0.0100, .wide = 0.0062 },
    };
}

pub const Mistake = obj.Mistake || error{ BrokenWeights, NotMakeHuman };

/// A body that has a head of its own. Everything is in metres.
pub const Naked = struct {
    points: []Point,
    places: []const Place,
    polygons: obj.Polygons,
    joints: Joints,
    holds: []const Holds,
};

/// How it calls our bones in its weights, and where in the mesh each one begins.
const Known = struct { bone: Bone, weights: []const u8, joint: []const u8 };

const known_bones = middle_bones ++ sideBones(.left) ++ sideBones(.right);

const middle_bones = [_]Known{
    .{ .bone = .hips, .weights = "pelvis", .joint = "joint-pelvis" },
    .{ .bone = .spine, .weights = "spine_01", .joint = "joint-spine-4" },
    .{ .bone = .chest, .weights = "spine_02", .joint = "joint-spine-3" },
    .{ .bone = .upperChest, .weights = "spine_03", .joint = "joint-spine-2" },
    .{ .bone = .neck, .weights = "neck_01", .joint = "joint-neck" },
    .{ .bone = .head, .weights = "head", .joint = "joint-head" },
};

fn sideBones(comptime side: bones.Side) [8 + 3 + 4 * 3]Known {
    const letter = @tagName(side)[0..1];
    const limbs = [_][3][]const u8{
        .{ "UpperLeg", "thigh", "upper-leg" },   .{ "LowerLeg", "calf", "knee" },
        .{ "Foot", "foot", "ankle" },            .{ "Toes", "ball", "foot-1" },
        .{ "Shoulder", "clavicle", "clavicle" }, .{ "UpperArm", "upperarm", "shoulder" },
        .{ "LowerArm", "lowerarm", "elbow" },    .{ "Hand", "hand", "hand" },
    };

    var all: []const Known = &.{};
    for (limbs) |limb| all = all ++ .{Known{
        .bone = side.bone(limb[0]),
        .weights = limb[1] ++ "_" ++ letter,
        .joint = "joint-" ++ letter ++ "-" ++ limb[2],
    }};
    for (bones.thumb_parts, "123") |part, number| all = all ++ .{Known{
        .bone = side.bone("Thumb" ++ part),
        .weights = "thumb_0" ++ .{number} ++ "_" ++ letter,
        .joint = "joint-" ++ letter ++ "-finger-1-" ++ .{number},
    }};
    for (bones.fingers, .{ "index", "middle", "ring", "pinky" }, "2345") |finger, name, place| {
        for (bones.finger_parts, "123") |part, number| all = all ++ .{Known{
            .bone = side.bone(finger ++ part),
            .weights = name ++ "_0" ++ .{number} ++ "_" ++ letter,
            .joint = "joint-" ++ letter ++ "-finger-" ++ .{ place, '-', number },
        }};
    }
    return all[0..all.len].*;
}

pub const read = hot.function("tailor.make_human.read", readNow);

fn readNow(gpa: Allocator, mesh: []const u8, weights: []const u8) Mistake!Naked {
    const shape = try obj.read(gpa, mesh);
    for (shape.points) |*point| for (point) |*value| {
        value.* = @floatCast(@as(f64, value.*) / metre);
    };
    const ground = (try middleOf(gpa, &shape, "joint-ground"))[1];
    for (shape.points) |*point| point[1] = @floatCast(point[1] - ground);

    for (shape.places) |*place| {
        if (place[0] > right_hand.from and place[0] < right_hand.to and place[1] < right_hand.below) place[1] -= right_hand.higher;
    }
    for (shape.places) |*place| for (place) |*value| {
        value.* = @floatCast(@as(f64, value.*) * picture.size + picture.begin);
    };
    return .{
        .points = shape.points,
        .places = shape.places,
        .polygons = shape.group("body") orelse return error.NotMakeHuman,
        .joints = try jointsOf(gpa, &shape),
        .holds = try readHolds(gpa, weights, shape.points.len),
    };
}

fn jointsOf(gpa: Allocator, shape: *const obj.Mesh) !Joints {
    var joints: Joints = .{ .begins = .initFill(vectors.all(0)), .tips = undefined };
    for (known_bones) |known| joints.begins.set(known.bone, try middleOf(gpa, shape, known.joint));
    joints.begins.set(.leftEye, try middleOf(gpa, shape, "helper-l-eye"));
    joints.begins.set(.rightEye, try middleOf(gpa, shape, "helper-r-eye"));

    for (bones.sides) |side| for (joints.tips.getPtr(side), "2345") |*tip, finger| {
        var name = "joint-?-finger-?-4".*;
        name[6] = @tagName(side)[0];
        name[15] = finger;
        tip.* = try middleOf(gpa, shape, &name);
    };
    return joints;
}

/// Each point of a group counts once.
fn middleOf(gpa: Allocator, shape: *const obj.Mesh, name: []const u8) !V3 {
    const group = shape.group(name) orelse return error.NotMakeHuman;
    var seen: std.AutoHashMapUnmanaged(u32, void) = .empty;
    defer seen.deinit(gpa);

    var sum = vectors.all(0);
    for (group.corners) |corner| {
        if ((try seen.getOrPut(gpa, corner.point)).found_existing) continue;
        sum += vectors.from(shape.points[corner.point]);
    }
    return sum / vectors.all(vectors.float(seen.count()));
}

fn readHolds(gpa: Allocator, text: []const u8, count: usize) ![]Holds {
    const Weights = struct { weights: std.json.ArrayHashMap([]const struct { u32, f32 }) };
    const file = std.json.parseFromSlice(Weights, gpa, text, .{ .ignore_unknown_fields = true }) catch |why| switch (why) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.BrokenWeights,
    };
    defer file.deinit();

    const holds = try gpa.alloc(Holds, count);
    @memset(holds, bones.nobody);
    for (known_bones) |known| {
        for (file.value.weights.map.get(known.weights) orelse return error.NotMakeHuman) |weight| {
            const point, const share = weight;
            if (point >= count) return error.BrokenWeights;
            holds[point].set(known.bone, share);
        }
    }
    return holds;
}
