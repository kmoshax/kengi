//! What a character is made of. Whoever fills this in makes sure that every index is inside its list.
const std = @import("std");
const gpu = @import("shaders");
const layout = @import("layout.zig");
const Toon = layout.Toon;
const Texture = @import("images").Texture;

pub const max_nodes = 512;
pub const max_faces = 96;

pub const Parts = struct {
    /// Parents come before their children.
    nodes: []const Node,
    bones: std.EnumArray(Bone, ?u16),
    looks_along: enum { minus_z, plus_z },
    gaze: Gaze,

    vertices: []const gpu.Vertex,
    indices: []const u32,
    pieces: []const Piece,
    joints: []const Joint,
    materials: []const Toon,
    /// Scanned materials that its cloth is made of.
    scans: []const Scan,
    textures: []const Texture,

    faces: []const Face,
    /// Those who can wear this body. With nobody it is always the same one.
    people: []const Somebody,
    springs: []const Spring,
    followers: []const Follower,
};

/// The name of a scanned material, and how many metres its pictures show from left to right.
pub const Scan = struct { name: []const u8, wide: f32 };

pub const Node = struct {
    parent: ?u16,
    position: [3]f32,
    rotation: [4]f32,
    scale: [3]f32,
};

/// A node that moves points, and what brings a point from the resting body into its space.
pub const Joint = struct { node: u16, inverse: [16]f32 };

/// Triangles that share a material. Their points count joints from `first_joint` on.
pub const Piece = struct {
    first: u32,
    count: u32,
    material: u32,
    first_joint: u32,
    seen_by: enum { everyone, others, self },
};

/// How the eyes follow something.
pub const Gaze = struct {
    moves: enum { bones, faces },
    inward: Reach = .{},
    outward: Reach = .{},
    down: Reach = .{},
    up: Reach = .{},

    /// The largest angle that counts, in degrees, and what it becomes: degrees for bones, or how much of a face.
    pub const Reach = struct { angle: f32 = 90, becomes: f32 = 10 };
};

/// One expression: points it moves, and materials it changes.
pub const Face = struct {
    /// Nothing for one of the character's own.
    expression: ?Expression,
    moves: []const Move,
    changes: []const Change,
    /// It shows fully or not at all.
    all_or_nothing: bool,
    takes: Takes,
    /// How far the lower teeth go down with it, from 0 to 1.
    opens_jaw: f32 = 0,

    pub const Move = struct { vertex: u32, position: [3]f32, normal: [3]f32 };

    /// What it leaves of the others, because it already closes the eyes or opens the mouth.
    pub const Takes = struct { blinking: Share = .nothing, looking: Share = .nothing, talking: Share = .nothing };
    pub const Share = enum { nothing, everything, as_much_as_it_shows };
};

/// What makes somebody different from others with the same body and clothes.
pub const Somebody = struct {
    /// From where the points are in the file to where theirs are.
    moves: []const Face.Move,
    features: layout.Features,
};

pub const Change = struct {
    material: u32,
    to: union(enum) {
        base: [4]f32,
        emissive: [3]f32,
        shade: [3]f32,
        matcap: [3]f32,
        rim: [3]f32,
        outline: [3]f32,
        uv: [4]f32,
    },
};

/// A chain of hair or cloth. The last one only marks the end.
pub const Spring = struct { links: []const Link, bumpers: []const Bumper };
pub const Link = struct { node: u16, stiffness: f32, gravity: f32, drag: f32, direction: [3]f32, radius: f32 };

/// Something round, from `a` to `b`, that hair and clothes do not go through.
pub const Bumper = struct { node: u16, a: [3]f32, b: [3]f32, radius: f32 };

/// A node that does what another one does.
pub const Follower = struct { node: u16, source: u16, weight: f32, how: How };
pub const How = union(enum) {
    copy,
    /// Only the turn around this axis.
    roll: Axis,
    /// Points this axis at the other node.
    aim: struct { axis: Axis, backwards: bool },
};
pub const Axis = enum { x, y, z };

/// The bones every person has, by the names VRM gives them.
pub const Bone = enum(u8) {
    hips,
    spine,
    chest,
    upperChest,
    neck,
    head,
    leftEye,
    rightEye,
    jaw,
    leftUpperLeg,
    leftLowerLeg,
    leftFoot,
    leftToes,
    rightUpperLeg,
    rightLowerLeg,
    rightFoot,
    rightToes,
    leftShoulder,
    leftUpperArm,
    leftLowerArm,
    leftHand,
    rightShoulder,
    rightUpperArm,
    rightLowerArm,
    rightHand,
    leftThumbMetacarpal,
    leftThumbProximal,
    leftThumbDistal,
    leftIndexProximal,
    leftIndexIntermediate,
    leftIndexDistal,
    leftMiddleProximal,
    leftMiddleIntermediate,
    leftMiddleDistal,
    leftRingProximal,
    leftRingIntermediate,
    leftRingDistal,
    leftLittleProximal,
    leftLittleIntermediate,
    leftLittleDistal,
    rightThumbMetacarpal,
    rightThumbProximal,
    rightThumbDistal,
    rightIndexProximal,
    rightIndexIntermediate,
    rightIndexDistal,
    rightMiddleProximal,
    rightMiddleIntermediate,
    rightMiddleDistal,
    rightRingProximal,
    rightRingIntermediate,
    rightRingDistal,
    rightLittleProximal,
    rightLittleIntermediate,
    rightLittleDistal,
};
pub const Expression = enum(u8) {
    happy,
    angry,
    sad,
    relaxed,
    surprised,
    /// Teeth together and eyes nearly closed. No file has it: shapes.zig makes it.
    pained,
    aa,
    ih,
    ou,
    ee,
    oh,
    blink,
    blinkLeft,
    blinkRight,
    lookUp,
    lookDown,
    lookLeft,
    lookRight,
    neutral,
    /// Small pupils. No file has it: eyes.zig makes it.
    narrow,

    // The single shapes of a face, as ARKit names them, and each side for itself.
    browDownLeft,
    browDownRight,
    browInnerUpLeft,
    browInnerUpRight,
    browOuterUpLeft,
    browOuterUpRight,
    cheekPuffLeft,
    cheekPuffRight,
    cheekSquintLeft,
    cheekSquintRight,
    cheekRaiserLeft,
    cheekRaiserRight,
    eyeBlinkLeft,
    eyeBlinkRight,
    eyeLookDownLeft,
    eyeLookDownRight,
    eyeLookInLeft,
    eyeLookInRight,
    eyeLookOutLeft,
    eyeLookOutRight,
    eyeLookUpLeft,
    eyeLookUpRight,
    eyeSquintLeft,
    eyeSquintRight,
    eyeWideLeft,
    eyeWideRight,
    jawForward,
    jawLeft,
    jawOpen,
    jawRight,
    mouthClose,
    mouthDimpleLeft,
    mouthDimpleRight,
    mouthFrownLeft,
    mouthFrownRight,
    mouthFunnel,
    mouthLeft,
    mouthLowerDownLeft,
    mouthLowerDownRight,
    mouthPressLeft,
    mouthPressRight,
    mouthPucker,
    mouthRight,
    mouthRollLower,
    mouthRollUpper,
    mouthShrugLower,
    mouthShrugUpper,
    mouthSmileLeft,
    mouthSmileRight,
    mouthStretchLeft,
    mouthStretchRight,
    mouthUpperUpLeft,
    mouthUpperUpRight,
    noseSneerLeft,
    noseSneerRight,

    /// What a mouth does while it talks.
    pub const mouths = [_]Expression{ .aa, .ih, .ou, .ee, .oh };
};
