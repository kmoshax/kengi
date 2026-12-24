//! Moves one character: a walk made from numbers, bones that follow others, hair and clothes that swing, and the face.
//! Everything here is in the space of the model: feet at zero, looking along -z.
const std = @import("std");
const math = @import("math");
const gpu = @import("shaders");
const pack = @import("parts.zig");
const DrawBody = @import("bridge").DrawBody;
const models = @import("model.zig");
const turns = @import("math").rotation;
const V3 = math.V3;
const splat = math.splat;
const Bone = pack.Bone;
const Expression = pack.Expression;
const Model = models.Model;
const moods = models.moods;
const Place = turns.Place;
const Q = turns.Q;
const none = turns.none;
const mul = turns.mul;
const back = turns.back;
const turn = turns.turn;
const rx = turns.rx;
const ry = turns.ry;
const rz = turns.rz;
const between = turns.between;
const mix = turns.mix;
const join = turns.join;

/// One character in the world.
pub const Body = struct {
    model: *const Model,
    places: [models.max_nodes]Place = undefined,
    /// The turn of each node from its parent.
    local: [models.max_nodes]Q = undefined,
    /// Where the end of each swinging bone is now and was a step ago, in the world.
    now: []V3,
    was: []V3,
    fresh: bool = true,
    ahead: f32 = 0,

    feet: V3 = @splat(0),
    yaw: f32 = 0,
    stride: f32 = 0,
    // These follow what the game says a little later, so that nothing snaps.
    speed: V3 = @splat(0),
    low: f32 = 0,
    air: f32 = 0,
    fallen: f32 = 0,
    ready: f32 = 0,
    /// What the hands hold, seen from the feet. It is kept while they let go.
    bar: struct { begin: V3, right_hand: f32, left_hand: f32 } = .{ .begin = @splat(0), .right_hand = 0, .left_hand = 0 },
    clock: f32 = 0,
    next_blink: f32 = 2,
    weights: [models.max_faces]f32 = @splat(0),
    /// The same after moods that block each other are taken out.
    shown: [models.max_faces]f32 = @splat(0),
    /// How far the hips are from their resting place.
    hips: V3 = @splat(0),
    last_used: u64 = 0,

    pub fn init(gpa: std.mem.Allocator, model: *const Model) !Body {
        const now = try gpa.alloc(V3, model.swings.len);
        errdefer gpa.free(now);
        return .{ .model = model, .now = now, .was = try gpa.alloc(V3, model.swings.len) };
    }
    pub fn free(b: *Body, gpa: std.mem.Allocator) void {
        gpa.free(b.now);
        gpa.free(b.was);
    }

    /// Moves the character on by `dt` seconds. `eye` is who is looking, so that faces can look back.
    pub fn step(b: *Body, look: DrawBody, eye: V3, dt_real: f32) void {
        const m = b.model;
        const dt = @min(dt_real, 0.1);
        const jumped = math.length(@as(V3, look.feet) - b.feet) > 2;
        b.fresh = b.fresh or jumped;
        b.feet = look.feet;
        b.yaw = look.yaw;
        b.clock += dt;
        const soon = 1 - @exp(-dt * 12);
        const facing = ry(-look.yaw);
        const way = turn(facing, @as(V3, look.velocity));
        b.speed += (way - b.speed) * splat(soon);
        b.low += (look.bent - b.low) * soon;
        b.air += ((if (look.grounded) @as(f32, 0) else 1) - b.air) * soon;
        b.fallen += (look.lying - b.fallen) * (1 - @exp(-dt * 7));
        if (look.holds_bar) b.bar = .{
            .begin = turn(facing, @as(V3, look.bar) - b.feet),
            .right_hand = look.right_hand,
            .left_hand = look.left_hand,
        };

        for (m.nodes, 0..) |n, i| b.local[i] = n.rotation;
        b.walk(look, dt);
        b.face(look, eye, dt);
        b.place(0);
        if (b.ready > 0.01) b.grip(look);
        for (m.holds) |h| b.hold(h);
        // Steps of the same length whatever the frame rate, so hair behaves the same on every computer.
        const pace = 1.0 / 60.0;
        b.ahead = @min(b.ahead + dt, 0.1);
        if (b.fresh) b.settle();
        while (b.ahead >= pace) : (b.ahead -= pace) b.swing(pace);
        b.fresh = false;
        b.hang();
    }

    /// Sets a human bone. `q` is seen from the front of a body standing with its arms out, whatever way the file
    /// has turned that bone.
    fn set(b: *Body, bone: Bone, q: Q) void {
        const n = b.model.node(bone) orelse return;
        const p = b.model.above(b.model.rest, b.model.nodes[n]).q;
        b.local[n] = mul(mul(back(p), mul(q, p)), @as(Q, b.model.nodes[n].rotation));
    }

    fn walk(b: *Body, look: DrawBody, dt: f32) void {
        const flat = V3{ b.speed[0], 0, b.speed[2] };
        const fast = math.length(flat);
        const run = std.math.clamp((fast - 2.5) / 3.5, 0, 1);
        const legs = b.model.legs * b.model.scale;
        // One full cycle is two steps. Longer legs and faster runs take longer steps.
        const cycle = legs * (1.7 + 1.5 * run);
        b.stride = @mod(b.stride + fast * dt / cycle, 1);
        const phase = b.stride * 2 * std.math.pi;
        const amount = @min(1, fast / 1.2) * (1 - b.air) * (1 - b.fallen);
        const forward: f32 = if (fast > 0.1) -flat[2] / fast else 0;
        const aside: f32 = if (fast > 0.1) flat[0] / fast else 0;
        const reach = (0.42 + 0.38 * run) * amount;
        const breath = @sin(b.clock * 1.7);
        const squat = b.low * 0.95 + b.air * 0.35;

        inline for (.{ .{
            Bone.leftUpperLeg,
            Bone.leftLowerLeg,
            Bone.leftFoot,
            0.0,
            1.0,
        }, .{ Bone.rightUpperLeg, Bone.rightLowerLeg, Bone.rightFoot, std.math.pi, -1.0 } }) |leg| {
            const t = phase + leg[3];
            const swing_leg = @sin(t) * reach;
            // The knee bends while the leg comes forward.
            const lift = @max(0, @cos(t)) * (0.55 + 0.75 * run) * amount;
            const thigh = swing_leg * forward + squat + run * 0.12 * amount + lift * 0.35;
            const knee = squat * 2 + lift + 0.06 + run * 0.2 * amount;
            b.set(leg[0], mul(rz(-swing_leg * aside + leg[4] * 0.03), rx(thigh)));
            b.set(leg[1], rx(-knee));
            b.set(leg[2], rx(knee - thigh - @max(0, -@sin(t)) * 0.35 * amount));
        }

        const pitch = std.math.clamp(look.pitch, -1.2, 1.2) * (1 - b.fallen);
        const lean = 0.05 * amount + 0.16 * run * amount * forward + 0.30 * b.low;
        const twist = @sin(phase) * 0.10 * amount;
        b.set(.spine, mul(ry(twist), rx(-lean * 0.6 + pitch * 0.25 + breath * 0.008)));
        b.set(.chest, mul(ry(twist), rx(-lean * 0.4 + pitch * 0.25 + breath * 0.012)));
        b.set(.neck, mul(ry(-twist), rx(lean * 0.5 + pitch * 0.2)));
        b.set(.head, mul(ry(-twist), rx(lean * 0.5 + pitch * 0.3 + @sin(b.clock * 0.6) * 0.015)));

        b.ready += ((if (look.holds_bar) @as(f32, 1) else 0) - b.ready) * (1 - @exp(-dt * 10));
        const ready = b.ready;
        inline for (.{ .{
            Bone.leftUpperArm,
            Bone.leftLowerArm,
            Bone.leftHand,
            1.0,
            std.math.pi,
        }, .{ Bone.rightUpperArm, Bone.rightLowerArm, Bone.rightHand, -1.0, 0.0 } }) |arm| {
            const side: f32 = arm[3];
            const t = @sin(phase + arm[4]) * (0.35 + 0.35 * run) * amount * forward;
            const down = 1.22 - 0.10 * run - 0.5 * b.air;
            const loose = mul(rx(t), rz(side * (down + breath * 0.01)));
            // Both hands forward, the right one near the shoulder and the left one further out.
            const held = if (side < 0) mul(rx(0.55), rz(side * 0.95)) else mul(mul(ry(-0.45), rx(1.05)), rz(side * 1.05));
            b.set(arm[0], mix(loose, held, ready));
            const bend = 0.25 + 0.95 * run * amount + 0.3 * b.air;
            const bend_held: f32 = if (side < 0) 1.75 else 0.75;
            b.set(arm[1], ry(-side * (bend + (bend_held - bend) * ready)));
            b.set(arm[2], none);
        }
        b.fingers(0.35 + 0.65 * ready);

        // The hips carry everything: they sink when the knees bend, and bob twice per cycle.
        const hips = b.model.node(.hips).?;
        b.hips = V3{ 0, -b.model.legs * (1 - @cos(squat)) - b.model.legs * 0.035 * (1 - @abs(@cos(phase))) * amount * (1 + run), 0 };
        const fall = b.fallen * b.fallen * (3 - 2 * b.fallen);
        b.set(.hips, mul(rx(fall * 1.5), mul(ry(-twist * 0.6 - aside * 0.25 * amount), rz(@sin(phase) * 0.03 * amount))));
        b.hips[1] -= fall * (b.model.rest[hips].p[1] * 0.88);
    }

    /// Brings both hands to what they hold.
    fn grip(b: *Body, look: DrawBody) void {
        const size = splat(1 / b.model.scale);
        const bar = b.bar;
        const way = rx(look.pitch);
        const ahead = turn(way, .{ 0, 0, -1 });
        const below = turn(way, .{ 0, -1, 0 });
        const half = std.math.pi / 2.0;
        // From arms out and palms down to: right palm turned left, left palm turned up.
        b.reachFor(.rightUpperArm, .rightLowerArm, .rightHand, (bar.begin + ahead * splat(bar.right_hand) + below * splat(0.07)) * size, .{ 0.75, -1, 0.35 }, mul(way, mul(rz(-half * 0.85), ry(half * 0.9))));
        b.reachFor(.leftUpperArm, .leftLowerArm, .leftHand, (bar.begin + ahead * splat(bar.left_hand) + below * splat(0.075)) * size, .{ -0.45, -1, 0 }, mul(way, mul(rz(2.5), ry(-half * 0.75))));
    }
    /// Bends an arm so that the wrist is at `goal`, with the elbow toward `side`.
    fn reachFor(b: *Body, upper: Bone, lower: Bone, hand: Bone, goal: V3, side: V3, palm: Q) void {
        const m = b.model;
        const u = m.node(upper).?;
        const l = m.node(lower).?;
        const h = m.node(hand).?;
        const from = b.places[u].p;
        const long = math.length(b.places[l].p - from);
        const rest = math.length(b.places[h].p - b.places[l].p);
        const far = std.math.clamp(math.length(goal - from), @abs(long - rest) * 1.05 + 1e-4, (long + rest) * 0.995);
        const to = math.normalize(goal - from);
        const c = std.math.clamp((long * long + far * far - rest * rest) / (2 * long * far), -1, 1);
        const out = math.normalize(side - to * splat(math.dot(side, to)));
        const elbow = from + to * splat(long * c) + out * splat(long * @sqrt(1 - c * c));
        b.point(u, b.places[l].p - from, elbow - from);
        b.point(l, b.places[h].p - b.places[l].p, from + to * splat(far) - b.places[l].p);
        const above = m.above(&b.places, m.nodes[h]).q;
        b.local[h] = mix(b.local[h], mul(back(above), mul(palm, m.rest[h].q)), b.ready);
        b.place(@min(h, u));
    }
    /// Turns a bone in the world so that `was` points along `goal`, as far as the hands are ready.
    fn point(b: *Body, n: usize, was: V3, goal: V3) void {
        const above = b.model.above(&b.places, b.model.nodes[n]).q;
        const q = mul(between(math.normalize(was), math.normalize(goal)), b.places[n].q);
        b.local[n] = mix(b.local[n], mul(back(above), q), b.ready);
        b.place(n);
    }

    fn fingers(b: *Body, curl: f32) void {
        inline for (.{ 0, 15 }, .{ 1.0, -1.0 }) |hand, side| for (0..15) |i| {
            const n = b.model.human[@backingInt(Bone.leftThumbMetacarpal) + hand + i];
            if (n < 0) continue;
            const index: usize = @intCast(n);
            const p = b.model.above(b.model.rest, b.model.nodes[index]).q;
            const q = if (i < 3) ry(-side * curl * 0.35) else rz(side * curl * 0.75);
            b.local[index] = mul(mul(back(p), mul(q, p)), @as(Q, b.model.nodes[index].rotation));
        };
    }

    fn face(b: *Body, look: DrawBody, eye: V3, dt: f32) void {
        const m = b.model;
        const asleep = look.lying > 0.5;
        var want: [moods]f32 = @splat(0);
        const of = struct {
            fn of(e: Expression) usize {
                return @backingInt(e);
            }
        }.of;
        if (asleep) {
            want[of(.blink)] = 1;
        } else {
            // Blinks come at uneven times and last about a seventh of a second.
            if (b.clock > b.next_blink + 0.14) b.next_blink = b.clock + 1.5 + 3.5 * @abs(@sin(b.clock * 12.9898));
            const t = (b.clock - b.next_blink) / 0.14;
            if (t > 0 and t < 1) want[of(.blink)] = @min(1, 2.4 * (1 - @abs(2 * t - 1)));
            if (look.mood < moods) want[look.mood] = 1;
            want[of(.aa)] = @max(want[of(.aa)], look.talk);
        }

        // Look at whoever is watching, if they are in front and near. Otherwise straight ahead.
        const head: V3 = .{ 0, m.tall * m.scale * 0.93, 0 };
        const to = turn(ry(-b.yaw), eye - (b.feet + head));
        const near = math.length(to) < 7 and to[2] < -0.3 and !asleep;
        const side: f32 = if (near) std.math.clamp(std.math.atan2(-to[0], -to[2]), -0.6, 0.6) else @sin(b.clock * 0.45) * 0.10;
        const up: f32 = if (near) std.math.clamp(std.math.atan2(to[1], @sqrt(to[0] * to[0] + to[2] * to[2])) - look.pitch * 0.9, -0.4, 0.4) else 0;
        const r = m.head.ranges;
        const mapped = struct {
            fn mapped(angle: f32, most: f32, out: f32) f32 {
                return @min(1, @abs(angle) * (180.0 / std.math.pi) / @max(most, 0.01)) * out;
            }
        }.mapped;
        const radians = std.math.pi / 180.0;
        if (m.head.eyes_by_bone != 0) {
            const tilt = (if (up > 0) mapped(up, r[6], r[7]) else -mapped(up, r[4], r[5])) * radians;
            const sign: f32 = if (side > 0) 1 else -1;
            // Positive turns left, which is outward for the left eye and inward for the right one.
            const out = mapped(side, r[2], r[3]) * radians * sign;
            const in = mapped(side, r[0], r[1]) * radians * sign;
            b.set(.leftEye, mul(ry(if (side > 0) out else in), rx(tilt)));
            b.set(.rightEye, mul(ry(if (side > 0) in else out), rx(tilt)));
        } else {
            want[of(if (side > 0) .lookLeft else .lookRight)] = mapped(side, r[2], r[3]);
            want[of(if (up > 0) .lookUp else .lookDown)] = if (up > 0) mapped(up, r[6], r[7]) else mapped(up, r[4], r[5]);
        }
        const soon = 1 - @exp(-dt * 25);
        for (m.faces, 0..) |f, i| {
            const goal = if (f.name < 0) 0 else want[@intCast(f.name)];
            b.weights[i] += (goal - b.weights[i]) * (if (f.name == of(.blink)) 1 else soon);
        }
        // Some moods already close the eyes or open the mouth, and must not be added to others that do.
        var left: [3]f32 = @splat(1);
        for (m.faces, 0..) |f, i| inline for (0..3) |k| {
            const how = f.blocks >> (2 * k) & 3;
            if (how == 1 and b.weights[i] > 0.01) left[k] = 0;
            if (how == 2) left[k] = @max(0, left[k] - b.weights[i]);
        };
        for (m.faces, 0..) |f, i| {
            const group: ?usize = switch (f.name) {
                of(.blink), of(.blinkLeft), of(.blinkRight) => 0,
                of(.lookUp), of(.lookDown), of(.lookLeft), of(.lookRight) => 1,
                of(.aa), of(.ih), of(.ou), of(.ee), of(.oh) => 2,
                else => null,
            };
            b.shown[i] = b.weights[i] * if (group) |g| left[g] else 1;
            if (f.binary != 0) b.shown[i] = if (b.shown[i] > 0.5) 1 else 0;
        }
    }

    /// Works out where every node from `from` on is. Parents always come first.
    fn place(b: *Body, from: usize) void {
        const m = b.model;
        for (m.nodes[from..], from..) |n, i| {
            var p: V3 = n.position;
            if (m.bone_of[i] == 0) p += turn(back(m.above(m.rest, n).q), b.hips);
            b.places[i] = join(m.above(&b.places, n), .{ .q = b.local[i], .p = p, .s = n.scale });
        }
    }

    fn hold(b: *Body, h: pack.Hold) void {
        const n: usize = @intCast(h.node);
        const from: usize = @intCast(h.source);
        const rest: Q = b.model.nodes[n].rotation;
        const source_rest: Q = b.model.nodes[from].rotation;
        const change = mul(back(source_rest), b.local[from]);
        const goal = switch (h.kind) {
            .copy => mul(rest, change),
            .roll => blk: {
                const in_parent = mul(mul(source_rest, change), back(source_rest));
                const q = mul(mul(back(rest), in_parent), rest);
                var axis: [3]f32 = @splat(0);
                axis[h.axis % 3] = 1;
                break :blk mul(rest, mul(back(between(axis, turn(q, axis))), q));
            },
            .aim => blk: {
                var axis: [3]f32 = @splat(0);
                axis[h.axis / 2] = if (h.axis % 2 == 0) 1 else -1;
                const above = b.model.above(&b.places, b.model.nodes[n]).q;
                const to = math.normalize(b.places[from].p - b.places[n].p);
                if (math.length(to) == 0) return;
                break :blk mul(mul(mul(back(above), between(turn(mul(above, rest), axis), to)), above), rest);
            },
            _ => unreachable,
        };
        b.local[n] = mix(rest, goal, h.weight);
        b.place(n);
    }

    // ---- hair and clothes, the way the VRM description says -------------------------------------------------

    fn world(b: *const Body, p: V3) V3 {
        return b.feet + turn(ry(b.yaw), p * splat(b.model.scale));
    }
    /// Where the end of a swinging bone rests, seen from the bone. The last one of a chain has none.
    fn tail(b: *const Body, s: pack.Spring, i: usize) ?V3 {
        const swings = b.model.swings[s.first..][0..s.count];
        const n = &b.model.nodes[@intCast(swings[i].node)];
        if (i + 1 < swings.len) {
            const next: usize = @intCast(swings[i + 1].node);
            const here = b.model.rest[@intCast(swings[i].node)];
            return turn(back(here.q), b.model.rest[next].p - here.p);
        }
        // Version 0 lets the last bone swing as if it went on for 7 cm.
        if (b.model.head.backwards == 0) return math.normalize(@as(V3, n.position)) * splat(0.07);
        return null;
    }
    fn settle(b: *Body) void {
        for (b.model.springs) |s| for (0..s.count) |i| {
            const at = s.first + i;
            const here = b.places[@intCast(b.model.swings[at].node)];
            b.now[at] = b.world(here.p + turn(here.q, b.tail(s, i) orelse V3{ 0, 0, 0 }));
            b.was[at] = b.now[at];
        };
    }
    fn swing(b: *Body, dt: f32) void {
        const m = b.model;
        const facing = ry(b.yaw);
        for (m.springs) |s| for (m.swings[s.first..][0..s.count], 0..) |x, i| {
            const rest_tail = b.tail(s, i) orelse continue;
            const long = math.length(rest_tail) * m.scale;
            if (long < 1e-5) continue;
            const n: usize = @intCast(x.node);
            const at = s.first + i;
            const above = m.above(&b.places, m.nodes[n]);
            const from = b.world(b.places[n].p);
            const resting = mul(mul(facing, above.q), @as(Q, m.nodes[n].rotation));
            const axis = math.normalize(rest_tail);
            var to = b.now[at] + (b.now[at] - b.was[at]) * splat(1 - x.drag) +
                turn(resting, axis) * splat(x.stiffness * dt * m.scale) + @as(V3, x.direction) * splat(x.gravity * dt * m.scale);
            to = from + math.normalize(to - from) * splat(long);
            for (m.groups[s.first_bumper..][0..s.bumpers]) |g| {
                const c = m.bumpers[g];
                const on = b.places[@intCast(c.node)];
                const p = b.world(on.p + turn(on.q, c.a));
                const q = b.world(on.p + turn(on.q, c.b));
                const line = q - p;
                const t = std.math.clamp(math.dot(to - p, line) / @max(math.dot(line, line), 1e-9), 0, 1);
                const middle = p + line * splat(t);
                const room = (c.radius + x.radius) * m.scale;
                const away = to - middle;
                if (math.length(away) >= room) continue;
                to = middle + math.normalize(away) * splat(room);
                to = from + math.normalize(to - from) * splat(long);
            }
            b.was[at] = b.now[at];
            b.now[at] = to;
            b.follow(n, resting, axis, to - from);
        };
    }
    /// Points a bone at where its end is, and moves what hangs on it.
    fn follow(b: *Body, n: usize, resting: Q, axis: V3, way: V3) void {
        b.local[n] = mul(@as(Q, b.model.nodes[n].rotation), between(axis, math.normalize(turn(back(resting), way))));
        // Only this chain below `n` has to move before its next bone is worked out.
        const m = b.model;
        b.places[n] = join(m.above(&b.places, m.nodes[n]), .{ .q = b.local[n], .p = m.nodes[n].position, .s = m.nodes[n].scale });
        for (m.nodes[n + 1 ..], n + 1..) |x, i| {
            if (x.parent < n) break;
            b.places[i] = join(m.above(&b.places, x), .{ .q = b.local[i], .p = x.position, .s = x.scale });
        }
    }
    /// The body has moved since the last step, so point every bone at its end again.
    fn hang(b: *Body) void {
        const m = b.model;
        const facing = ry(b.yaw);
        for (m.springs) |s| for (0..s.count) |i| {
            const rest_tail = b.tail(s, i) orelse continue;
            if (math.length(rest_tail) < 1e-5) continue;
            const n: usize = @intCast(m.swings[s.first + i].node);
            const resting = mul(mul(facing, m.above(&b.places, m.nodes[n]).q), @as(Q, m.nodes[n].rotation));
            b.follow(n, resting, math.normalize(rest_tail), b.now[s.first + i] - b.world(b.places[n].p));
        };
    }

    // ---- for the GPU ----------------------------------------------------------------------------------------

    /// Three rows for each joint: from the resting body to the world.
    pub fn write(b: *const Body, out: []gpu.Bone) void {
        const m = b.model;
        const facing = ry(b.yaw);
        for (m.joints, out[0..m.joints.len]) |j, *bone| {
            const at = b.places[@intCast(j.node)];
            const q = mul(facing, at.q);
            const size = at.s * splat(m.scale);
            const x = turn(q, .{ size[0], 0, 0 });
            const y = turn(q, .{ 0, size[1], 0 });
            const z = turn(q, .{ 0, 0, size[2] });
            const p = b.world(at.p);
            inline for (.{ &bone.x, &bone.y, &bone.z }, 0..) |row, r| inline for (row, 0..) |*o, k| {
                o.* = x[r] * j.inverse[k * 4] + y[r] * j.inverse[k * 4 + 1] + z[r] * j.inverse[k * 4 + 2] + (if (k == 3) p[r] else 0);
            };
        }
    }
    /// The materials, with what the moods change about them.
    pub fn writeToons(b: *const Body, out: []gpu.Toon) void {
        const m = b.model;
        @memcpy(out[0..m.toons.len], m.toons);
        for (m.faces, 0..) |f, i| {
            const w = b.shown[i];
            if (w < 0.004) continue;
            for (m.changes[f.first_change..][0..f.changes]) |x| {
                const from = m.toons[x.material];
                const o = &out[x.material];
                switch (x.kind) {
                    .uv => shift(&o.uv, .{ 0, 0, 1, 1 }, x.to, w),
                    .base => shift(&o.base, from.base, x.to, w),
                    inline .emissive, .shade, .matcap, .rim, .outline => |k| shift(&@field(o, @tagName(k)), @field(from, @tagName(k)), x.to[0..3].*, w),
                    _ => unreachable,
                }
            }
        }
    }
    fn shift(o: anytype, from: @TypeOf(o.*), to: @TypeOf(o.*), w: f32) void {
        for (o, from, to) |*v, a, b| v.* += (b - a) * w;
    }
    /// How far the moods move each point in the soft range: place, then normal.
    pub fn writeFace(b: *const Body, out: []gpu.Soft) void {
        const m = b.model;
        @memset(out[0..m.soft_count], std.mem.zeroes(gpu.Soft));
        for (m.faces, 0..) |f, i| {
            const w = b.shown[i];
            if (w < 0.004) continue;
            for (m.moves[f.first..][0..f.count]) |x| {
                const o = &out[x.vertex - m.soft_first];
                inline for (0..3) |k| {
                    o.position[k] += x.position[k] * w;
                    o.normal[k] += x.normal[k] * w;
                }
            }
        }
    }
};
