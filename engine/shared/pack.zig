//! .kengi files, the only format the engine reads. The programs in convert/ write them, and take the structs below as
//! the description of what goes where. The bytes are used where they are: nothing is converted here.
//!
//! A file starts with "KENGI001" and the number of sections. Then comes for each its name, place and size.
const std = @import("std");
const gpu = @import("gpu.zig");

/// A file with these sections. Each field is named like its section, and its type is what the section is a list of.
pub fn File(comptime Sections: type) type {
    return struct {
        bytes: []align(16) const u8,

        const Self = @This();
        const Section = std.meta.FieldEnum(Sections);
        const Entry = extern struct { name: [8]u8, at: u32, size: u32 };

        /// Afterwards no section reaches outside the file. Numbers inside a section are for the caller to check.
        pub fn read(gpa: std.mem.Allocator, io: std.Io, path: []const u8) !Self {
            const bytes = try std.Io.Dir.cwd().readFileAllocOptions(io, path, gpa, .unlimited, .@"16", null);
            errdefer gpa.free(bytes);
            const f: Self = .{ .bytes = bytes };
            if (bytes.len < 16 or !std.mem.eql(u8, bytes[0..8], "KENGI001")) return error.NotAKengiFile;
            const n = std.mem.readInt(u32, bytes[8..12], .little);
            if (n > 64 or 16 + @as(usize, n) * @sizeOf(Entry) > bytes.len) return error.BrokenFile;
            for (f.entries()) |e| if (e.at % 16 != 0 or @as(u64, e.at) + e.size > bytes.len) return error.BrokenFile;
            inline for (comptime std.enums.values(Section)) |s| {
                if (f.find(s)) |e| if (e.size % @sizeOf(Item(s)) != 0) return error.BrokenFile;
            }
            return f;
        }
        pub fn free(f: Self, gpa: std.mem.Allocator) void {
            gpa.free(f.bytes);
        }

        fn Item(comptime s: Section) type {
            return @FieldType(Sections, @tagName(s));
        }
        fn entries(f: Self) []const Entry {
            const n = std.mem.readInt(u32, f.bytes[8..12], .little);
            return @as([*]const Entry, @ptrCast(f.bytes[16..].ptr))[0..n];
        }
        fn find(f: Self, s: Section) ?Entry {
            for (f.entries()) |*e| if (std.mem.eql(u8, std.mem.sliceTo(&e.name, 0), @tagName(s))) return e.*;
            return null;
        }
        /// Empty when the file has no such section.
        pub fn list(f: Self, comptime s: Section) []const Item(s) {
            const e = f.find(s) orelse return &.{};
            const bytes = f.bytes[e.at..][0..e.size];
            return @as([*]const Item(s), @ptrCast(@alignCast(bytes.ptr)))[0 .. bytes.len / @sizeOf(Item(s))];
        }
    };
}

/// True when `count` items from `first` on are inside a list of `len`.
pub fn within(first: u32, count: u32, len: usize) bool {
    return @as(u64, first) + count <= len;
}

// ---- maps --------------------------------------------------------------------------------------------------------

pub const Map = File(struct {
    vertices: gpu.Vertex,
    indices: u32,
    parts: Part,
    material: gpu.Material,
    solids: Solid,
    faces: Plane,
    spawns: Start,
    lamps: gpu.Lamp,
});
/// Triangles that share a material.
pub const Part = extern struct { first: u32, count: u32, material: u32, unused: u32 };
/// A solid shape without dents: everything behind all of its planes.
pub const Solid = extern struct {
    low: [3]f32,
    first: u32,
    high: [3]f32,
    planes: packed struct(u32) {
        count: u31,
        /// Stops players but not bullets.
        only_players: bool,
    },
};
/// Everything up to `far` along `normal` is behind it.
pub const Plane = extern struct { normal: [3]f32, far: f32 };
/// Where a player starts. Team 0 is for everyone.
pub const Start = extern struct { position: [3]f32, yaw: f32, team: u32, unused: [3]u32 };

/// Files may come from anywhere, so every number that points somewhere is looked at once, here.
pub fn readMap(gpa: std.mem.Allocator, io: std.Io, path: []const u8) !Map {
    const m = try Map.read(gpa, io, path);
    errdefer m.free(gpa);
    const points = m.list(.vertices).len;
    const order = m.list(.indices);
    for (order) |i| if (i >= points) return error.BrokenFile;
    for (m.list(.parts)) |x| if (!within(x.first, x.count, order.len) or x.material >= m.list(.material).len) return error.BrokenFile;
    for (m.list(.solids)) |x| if (!within(x.first, x.planes.count, m.list(.faces).len)) return error.BrokenFile;
    return m;
}

// ---- characters --------------------------------------------------------------------------------------------------

/// engine/draw/model.zig reads these.
pub const Character = File(struct {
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
