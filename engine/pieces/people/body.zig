//! One character in the world. A step sets the turn of every node, from the legs up to the last strand of hair.
//! Everything is in the space of the model: feet at zero, looking along -z.
const std = @import("std");
const hot = @import("hot");
const math = @import("math");
const layout = @import("layout.zig");
const DrawBody = @import("share.zig").DrawBody;
const parts = @import("parts.zig");
const Examination = @import("examine.zig").Examination;
const Face = @import("face.zig").Face;
const Gait = @import("gait.zig").Gait;
const Gaze = @import("gaze.zig").Gaze;
const Around = @import("gaze.zig").Around;
const Limp = @import("limp.zig").Limp;
const Motion = @import("limp.zig").Motion;
const Pile = @import("limp.zig").Pile;
const Sway = @import("sway.zig").Sway;
const Model = @import("model.zig").Model;
const Bone = parts.Bone;
const Side = @import("steps.zig").Side;
const rotation = math.rotation;
const Place = rotation.Place;
const Q = rotation.Q;
const V3 = math.V3;
const mul = rotation.mul;
const back = rotation.back;
const splat = math.splat;

/// What a body remembers from one picture to the next, so that another one can go on as it does. Hair and cloth find their way back by
/// themselves, and whoever lies falls again.
pub const Stance = struct {
    feet: V3,
    yaw: f32,
    hips: V3,
    arms_moved: std.EnumArray(Side, V3),
    clock: f32,
    gait: Gait,
    motion: Motion,
    sits: bool,
    gaze: Gaze,
    face: Face,
};

/// Moving further than this in one picture is being placed somewhere else.
const longest_step = 2;

pub const Body = struct {
    model: *const Model,
    /// The turn of each node from its parent.
    turns: [parts.max_nodes]Q = undefined,
    places: [parts.max_nodes]Place = undefined,

    feet: V3 = @splat(0),
    yaw: f32 = 0,
    /// How far the hips are from their resting place.
    hips: V3 = @splat(0),
    /// Arms without a body begin wherever they have to, because nobody sees where that is.
    arms_moved: std.EnumArray(Side, V3) = .initFill(@splat(0)),
    clock: f32 = 0,

    gait: Gait = .{},
    motion: Motion = .{},
    sits: bool = false,
    /// While nothing holds it up.
    limp: ?Limp = null,
    gaze: Gaze,
    face: Face = .{},
    /// Nobody in particular when the file has only one.
    somebody: ?usize = null,
    /// Below 0 when the file says it.
    tone: f32 = -1,
    sway: Sway,
    examination: Examination = .{},
    last_used: u64 = 0,
    /// Whether the last picture showed it too.
    was_there: bool = false,
    /// As they were written for the last picture.
    joints: []layout.Bone,

    /// Two with different keys never look around in the same way.
    pub fn init(gpa: std.mem.Allocator, model: *const Model, key: u32) !Body {
        const joints = try gpa.alloc(layout.Bone, model.parts.joints.len);
        errdefer gpa.free(joints);
        var self: Body = .{ .model = model, .gaze = .init(key), .sway = try .init(gpa, model.link_count), .joints = joints };
        @memcpy(self.places[0..model.rest.len], model.rest);
        return self;
    }

    pub fn stance(self: *const Body) Stance {
        var result: Stance = undefined;
        inline for (@typeInfo(Stance).@"struct".field_names) |name| @field(result, name) = @field(self, name);
        return result;
    }

    pub fn take(self: *Body, other: Stance) void {
        inline for (@typeInfo(Stance).@"struct".field_names) |name| @field(self, name) = @field(other, name);
        self.examination = .{};
    }

    pub fn free(self: *Body, gpa: std.mem.Allocator) void {
        gpa.free(self.joints);
        self.sway.free(gpa);
    }

    /// Moves the character on by `seconds`.
    /// `world` is what the feet stand on, and `pile` has moved already.
    pub fn step(self: *Body, look: DrawBody, around: Around, world: anytype, pile: *Pile, seconds: f32) void {
        const dt = @min(seconds, 0.1);
        self.somebody = self.model.somebody(look.somebody);
        self.tone = look.tone;
        self.gait.climb.follow(look, dt);
        self.yaw = if (look.only_arms) look.yaw else if (look.sits) look.seat.yaw else self.gait.climb.facing(look.yaw);
        if (look.only_arms) return self.raiseArms(look, pile, dt);
        const has_a_pose = self.motion.has_places;
        // Somebody comes to life again, maybe not far from where they lay.
        const rises = self.limp != null and !look.limp;
        if (rises) self.rise(pile);
        if (look.limp and self.limp == null and has_a_pose) self.limp = .begin(pile, self, world);

        const feet: V3 = look.feet;
        if (!has_a_pose or rises or look.sits != self.sits or math.length(feet - self.feet) > longest_step) self.arrive(look);
        self.sits = look.sits;
        self.feet = feet;
        self.clock += dt;

        if (self.limp) |*limp| {
            limp.push(pile, look.push, dt);
            limp.pose(pile, self, dt);
            self.face.step(self, look, dt);
            self.placeFrom(0);
        } else {
            for (self.model.parts.nodes, 0..) |node, i| self.turns[i] = node.rotation;
            self.gaze.step(self, look, around, world, dt);
            if (look.sits) self.gait.sit(self, look, dt) else self.gait.walk(self, look, world, dt);
            self.face.step(self, look, dt);
            self.placeFrom(0);
            self.gait.reach(self, look, dt);
            self.motion.follow(self, look.velocity, dt);
        }
        for (self.model.parts.followers) |follower| self.follow(follower);
        self.sway.step(self, dt);
    }

    /// Only the arms, as somebody sees them who holds something.
    fn raiseArms(self: *Body, look: DrawBody, pile: *Pile, dt: f32) void {
        // Whoever gets a whole body again appears anew.
        self.vanish(pile);
        self.feet = look.feet;
        self.clock += dt;
        for (self.model.parts.nodes, 0..) |node, i| self.turns[i] = node.rotation;
        self.gait.raiseArms(self, look, dt);
        for (self.model.parts.followers) |follower| self.follow(follower);
        self.sway.step(self, dt);
    }

    /// It was put somewhere else, so nothing goes on from where it was.
    fn arrive(self: *Body, look: DrawBody) void {
        self.sway.settled = false;
        self.arms_moved = .initFill(@splat(0));
        self.gait.arrive(self.model, look);
        self.motion.has_places = false;
        self.examination = .{};
    }

    /// Nobody sees it any more.
    pub fn vanish(self: *Body, pile: *Pile) void {
        self.rise(pile);
        self.motion.has_places = false;
    }

    /// Something holds it up again.
    fn rise(self: *Body, pile: *Pile) void {
        const limp = self.limp orelse return;
        limp.end(pile);
        self.limp = null;
        self.gait.steps.forget();
    }

    /// Turns a bone. `q` is seen from the front of a body that stands with its arms out, whatever way the file has turned the bone.
    pub fn turnBone(self: *Body, bone: Bone, q: Q) void {
        const n = self.model.node(bone) orelse return;
        const node = self.model.parts.nodes[n];
        const parent = self.model.above(self.model.rest, node).q;
        self.turns[n] = mul(mul(back(parent), mul(q, parent)), @as(Q, node.rotation));
    }

    /// Works out where every node from `first` on is.
    pub fn placeFrom(self: *Body, first: usize) void {
        for (first..self.model.parts.nodes.len) |n| self.placeNode(n);
    }

    pub fn placeNode(self: *Body, n: usize) void {
        const model = self.model;
        const node = model.parts.nodes[n];
        var position: V3 = node.position;
        if (model.bone_of[n] == .hips) position += rotation.turn(back(model.above(model.rest, node).q), self.hips);
        self.places[n] = rotation.join(self.above(n), .{ .q = self.turns[n], .p = position, .s = node.scale });
        if (model.bone_of[n] == .leftUpperArm) self.places[n].p += self.arms_moved.get(.left);
        if (model.bone_of[n] == .rightUpperArm) self.places[n].p += self.arms_moved.get(.right);
    }

    pub fn above(self: *const Body, n: usize) Place {
        return self.model.above(&self.places, self.model.parts.nodes[n]);
    }

    /// Where it sees from, in the world.
    pub fn eyes(self: *const Body) V3 {
        const head = self.places[self.model.node(.head).?];
        return self.toWorld(head.p + rotation.turn(head.q, self.model.sees_from));
    }

    /// Between the ears, in the world.
    pub fn middleOfHead(self: *const Body) V3 {
        const head = self.places[self.model.node(.head).?];
        const rest = self.model.rest[self.model.node(.head).?];
        // At rest they look along -z.
        const to_eyes = rotation.turn(rest.q, self.model.sees_from) * V3{ 1, 1, 0 };
        return self.toWorld(head.p + rotation.turn(mul(head.q, back(rest.q)), to_eyes));
    }

    /// Of the hips, in the world.
    pub fn middle(self: *const Body) V3 {
        return self.toWorld(self.places[self.model.node(.hips).?].p);
    }

    pub const Ball = struct { middle: V3, radius: f32 };

    /// All of it is inside.
    pub fn ball(self: *const Body) Ball {
        var low: V3 = splat(std.math.inf(f32));
        var high: V3 = splat(-std.math.inf(f32));
        for (self.model.parts.joints) |joint| {
            low = @min(low, self.places[joint.node].p);
            high = @max(high, self.places[joint.node].p);
        }
        return .{
            .middle = self.toWorld((low + high) * splat(0.5)),
            .radius = math.length(high - low) * 0.5 * self.model.scale + self.model.reach,
        };
    }

    pub fn toWorld(self: *const Body, position: V3) V3 {
        return self.feet + rotation.turn(rotation.ry(self.yaw), position * splat(self.model.scale));
    }

    pub fn toModel(self: *const Body, position: V3) V3 {
        return rotation.turn(rotation.ry(-self.yaw), position - self.feet) / splat(self.model.scale);
    }

    fn follow(self: *Body, follower: parts.Follower) void {
        const nodes = self.model.parts.nodes;
        const rest: Q = nodes[follower.node].rotation;
        const source_rest: Q = nodes[follower.source].rotation;
        const change = mul(back(source_rest), self.turns[follower.source]);

        const goal = switch (follower.how) {
            .copy => mul(rest, change),
            .roll => |axis| rolled(rest, source_rest, change, along(axis)),
            .aim => |aim| self.aimed(follower, if (aim.backwards) -along(aim.axis) else along(aim.axis)) orelse return,
        };
        self.turns[follower.node] = rotation.mix(rest, goal, follower.weight);
        self.placeFrom(follower.node);
    }

    fn rolled(rest: Q, source_rest: Q, change: Q, axis: V3) Q {
        const in_parent = mul(mul(source_rest, change), back(source_rest));
        const here = mul(mul(back(rest), in_parent), rest);
        return mul(rest, mul(back(rotation.between(axis, rotation.turn(here, axis))), here));
    }

    fn aimed(self: *const Body, follower: parts.Follower, axis: V3) ?Q {
        const rest: Q = self.model.parts.nodes[follower.node].rotation;
        const parent = self.above(follower.node).q;
        const way = math.normalize(self.places[follower.source].p - self.places[follower.node].p);
        if (math.length(way) == 0) return null;
        return mul(mul(mul(back(parent), rotation.between(rotation.turn(mul(parent, rest), axis), way)), parent), rest);
    }

    fn along(axis: parts.Axis) V3 {
        return switch (axis) {
            .x => .{ 1, 0, 0 },
            .y => .{ 0, 1, 0 },
            .z => .{ 0, 0, 1 },
        };
    }

    /// For each joint, what brings a point from the resting body to the world.
    pub const writeJoints = hot.function("Body.writeJoints", writeJointsNow);

    fn writeJointsNow(self: *const Body, out: []layout.Bone) void {
        const facing = rotation.ry(self.yaw);
        for (self.model.parts.joints, out) |joint, *bone| {
            const place = self.places[joint.node];
            const q = mul(facing, place.q);
            const size = place.s * splat(self.model.scale);
            const x = rotation.turn(q, .{ size[0], 0, 0 });
            const y = rotation.turn(q, .{ 0, size[1], 0 });
            const z = rotation.turn(q, .{ 0, 0, size[2] });
            const position = self.toWorld(place.p);

            inline for (.{ &bone.x, &bone.y, &bone.z }, 0..) |row, r| {
                for (row, 0..) |*value, k| {
                    const inverse = joint.inverse[k * 4 ..][0..3];
                    value.* = x[r] * inverse[0] + y[r] * inverse[1] + z[r] * inverse[2];
                }
                row[3] += position[r];
            }
        }
    }
};
