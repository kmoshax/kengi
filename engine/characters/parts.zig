//! What a character is made of.
const gpu = @import("shaders");

pub const Character = @import("scene").File(struct {
    model: Header,
    nodes: Joint,
    /// Which node each `Bone` is, or -1.
    human: i32,
    vertices: gpu.Vertex,
    indices: u32,
    parts: BodyPart,
    joints: Skin,
    toon: gpu.Toon,
    textures: Texture,
    pixels: u8,
    faces: Mood,
    moves: Move,
    changes: Change,
    bumpers: Bumper,
    groups: u32,
    springs: Spring,
    swings: Swing,
    holds: Hold,
});
pub const Header = extern struct {
    /// 1 when the body looks along +z.
    backwards: u32,
    /// 1 when the eyes turn by bone, 0 when an expression moves them.
    eyes_by_bone: u32,
    expressions: u32,
    unused: u32,
    eyes: [4]f32,
    /// How far the eyes follow: inward, outward, down and up. Each is the largest angle and what that becomes.
    ranges: [8]f32,
};
/// One node of the skeleton. Parents come before their children.
pub const Joint = extern struct { position: [3]f32, parent: i32, rotation: [4]f32, scale: [3]f32, unused: u32 };
/// A node that moves points, and what brings a point from the resting body into its space.
pub const Skin = extern struct { node: i32, unused: [3]u32, inverse: [16]f32 };
pub const BodyPart = extern struct {
    first: u32,
    count: u32,
    material: u32,
    joints: u32,
    view: enum(u32) { always, only_others, only_self, without_head, _ },
    unused: [3]u32,
};
/// `size` bytes from `first` on hold every level of the picture, the largest first.
pub const Texture = extern struct { width: u32, height: u32, levels: u32, first: u32, size: u32, color: u32, unused: [2]u32 };
/// What one expression does: points it moves, and materials it changes.
pub const Mood = extern struct {
    /// An `Expression`, or -1 for one of the model's own.
    name: i32,
    first: u32,
    count: u32,
    first_change: u32,
    changes: u32,
    binary: u32,
    /// What it takes away from blinking, looking and talking, 2 bits each: 0 nothing, 1 all, 2 as much as it shows.
    blocks: u32,
    unused: u32,
};
pub const Move = extern struct { position: [3]f32, vertex: u32, normal: [3]f32, unused: u32 };
/// An expression can also change a colour of a material, or shift its picture.
pub const Change = extern struct {
    material: u32,
    kind: enum(u32) { base, emissive, shade, matcap, rim, outline, uv, _ },
    unused: [2]u32,
    to: [4]f32,
};
/// Something round that hair and clothes do not go through.
pub const Bumper = extern struct { a: [3]f32, radius: f32, b: [3]f32, node: i32 };
/// A chain of joints that swings.
pub const Spring = extern struct { first: u32, count: u32, center: i32, first_bumper: u32, bumpers: u32, unused: [3]u32 };
pub const Swing = extern struct { node: i32, stiffness: f32, gravity: f32, drag: f32, direction: [3]f32, radius: f32 };
/// A node that follows another one.
pub const Hold = extern struct { kind: enum(u32) { roll, aim, copy, _ }, node: i32, source: i32, axis: u32, weight: f32, unused: [3]f32 };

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
};
