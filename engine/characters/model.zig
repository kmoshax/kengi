//! A character as it is in its file, checked and ready to move.
const std = @import("std");
const gpu = @import("shaders");
const pack = @import("parts.zig");
const within = @import("scene").within;
const turn = @import("math").rotation;
const Bone = pack.Bone;
const Place = turn.Place;

const bones = std.enums.values(Bone).len;
/// How many expressions there are.
pub const moods = std.enums.values(pack.Expression).len;
pub const max_nodes = 512;
pub const max_faces = 64;

pub const Model = struct {
    file: pack.Character,
    head: *const pack.Header,
    nodes: []const pack.Joint,
    human: []const i32,
    joints: []const pack.Skin,
    parts: []const pack.BodyPart,
    toons: []const gpu.Toon,
    faces: []const pack.Mood,
    moves: []const pack.Move,
    changes: []const pack.Change,
    springs: []const pack.Spring,
    swings: []const pack.Swing,
    bumpers: []const pack.Bumper,
    groups: []const u32,
    holds: []const pack.Hold,
    points: u32,
    /// The points that moods can move are all inside this range.
    soft_first: u32,
    soft_count: u32,
    /// Where everything is in the resting pose, already turned to look along -z.
    rest: []Place,
    /// Which human bone a node is, or 255.
    bone_of: []u8,
    tall: f32,
    legs: f32,
    /// Makes every character as tall as the players the game moves.
    scale: f32,

    pub fn read(gpa: std.mem.Allocator, io: std.Io, path: []const u8) !Model {
        const file = try pack.Character.read(gpa, io, path);
        errdefer file.free(gpa);
        const heads = file.list(.model);
        if (heads.len != 1) return error.NotACharacter;
        var m: Model = .{
            .file = file,
            .head = &heads[0],
            .nodes = file.list(.nodes),
            .human = file.list(.human),
            .joints = file.list(.joints),
            .parts = file.list(.parts),
            .toons = file.list(.toon),
            .faces = file.list(.faces),
            .moves = file.list(.moves),
            .changes = file.list(.changes),
            .springs = file.list(.springs),
            .swings = file.list(.swings),
            .bumpers = file.list(.bumpers),
            .groups = file.list(.groups),
            .holds = file.list(.holds),
            .points = @intCast(file.list(.vertices).len),
            .soft_first = 0,
            .soft_count = 0,
            .rest = undefined,
            .bone_of = undefined,
            .tall = 0,
            .legs = 0,
            .scale = 1,
        };
        try m.check();
        m.rest = try gpa.alloc(Place, m.nodes.len);
        errdefer gpa.free(m.rest);
        m.bone_of = try gpa.alloc(u8, m.nodes.len);
        @memset(m.bone_of, 255);
        for (m.human, 0..) |n, i| if (n >= 0) {
            m.bone_of[@intCast(n)] = @intCast(i);
        };
        for (m.nodes, 0..) |n, i| m.rest[i] = turn.join(m.above(m.rest, n), .{ .q = n.rotation, .p = n.position, .s = n.scale });
        for (file.list(.vertices)) |v| m.tall = @max(m.tall, v.position[1]);
        if (!(m.tall > 0.2 and m.tall < 20)) return error.StrangeSize;
        m.scale = 1.75 / m.tall;
        m.legs = m.rest[@intCast(m.human[@backingInt(Bone.leftUpperLeg)])].p[1];
        if (m.moves.len > 0) {
            var low: u32 = std.math.maxInt(u32);
            var high: u32 = 0;
            for (m.moves) |x| {
                low = @min(low, x.vertex);
                high = @max(high, x.vertex);
            }
            m.soft_first = low;
            m.soft_count = high - low + 1;
        }
        return m;
    }
    pub fn free(m: *Model, gpa: std.mem.Allocator) void {
        gpa.free(m.rest);
        gpa.free(m.bone_of);
        m.file.free(gpa);
    }
    /// Files may come from anywhere, so every number that points somewhere is looked at once, here.
    fn check(m: *const Model) !void {
        const n: i32 = @intCast(m.nodes.len);
        const bad = error.BrokenFile;
        if (n == 0 or n > max_nodes or m.human.len != bones or m.faces.len > max_faces or m.head.expressions != moods) return bad;
        for (m.nodes, 0..) |x, i| if (x.parent < -1 or x.parent >= @as(i32, @intCast(i))) return bad;
        for (m.human) |x| if (x < -1 or x >= n) return bad;
        for ([_]Bone{
            .hips,
            .spine,
            .head,
            .leftUpperLeg,
            .leftLowerLeg,
            .leftFoot,
            .rightUpperLeg,
            .rightLowerLeg,
            .rightFoot,
            .leftUpperArm,
            .leftLowerArm,
            .leftHand,
            .rightUpperArm,
            .rightLowerArm,
            .rightHand,
        }) |b| if (m.human[@backingInt(b)] < 0) return error.MissingBone;
        for (m.joints) |x| if (x.node < 0 or x.node >= n) return bad;
        const vertices = m.file.list(.vertices);
        const order = m.file.list(.indices);
        for (m.parts) |x| {
            if (!within(x.first, x.count, order.len) or x.material >= m.toons.len) return bad;
            for (order[x.first..][0..x.count]) |v| for (vertices[v].joints) |j| if (x.joints + @as(usize, j) >= m.joints.len) return bad;
        }
        for (m.moves) |x| if (x.vertex >= m.points) return bad;
        for (m.faces) |x| if (!within(x.first, x.count, m.moves.len)) return bad;
        for (m.faces) |x| if (!within(x.first_change, x.changes, m.changes.len)) return bad;
        for (m.changes) |x| if (x.material >= m.toons.len or @backingInt(x.kind) > 6) return bad;
        for (m.springs) |x| if (!within(x.first, x.count, m.swings.len) or !within(x.first_bumper, x.bumpers, m.groups.len) or x.center >= n) return bad;
        for (m.swings) |x| if (x.node < 0 or x.node >= n) return bad;
        for (m.bumpers) |x| if (x.node < 0 or x.node >= n) return bad;
        for (m.groups) |x| if (x >= m.bumpers.len) return bad;
        for (m.holds) |x| if (@backingInt(x.kind) > 2 or x.node < 0 or x.node >= n or x.source < 0 or x.source >= n or x.axis > 5) return bad;
        const pictures = m.file.list(.textures);
        const bytes = m.file.list(.pixels).len;
        for (pictures) |x| if (!within(x.first, x.size, bytes) or x.width == 0 or x.height == 0 or x.width > 8192 or x.height > 8192 or x.levels == 0 or x.levels > 14) return bad;
        for (m.toons) |x| inline for (comptime std.meta.fieldNames(gpu.Toon)) |name| if (comptime std.mem.endsWith(u8, name, "_map")) {
            if (@field(x, name) < -1 or @field(x, name) >= @as(i32, @intCast(pictures.len))) return bad;
        };
    }
    /// Where the parent of `n` is.
    pub fn above(m: *const Model, places: []const Place, n: pack.Joint) Place {
        if (n.parent >= 0) return places[@intCast(n.parent)];
        return .{ .q = if (m.head.backwards != 0) .{ 0, 1, 0, 0 } else turn.none };
    }
    pub fn node(m: *const Model, b: Bone) ?usize {
        const n = m.human[@backingInt(b)];
        return if (n < 0) null else @intCast(n);
    }
};
