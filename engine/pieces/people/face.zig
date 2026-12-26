//! Blinking, talking, moods, and where the eyes look.
const std = @import("std");
const math = @import("math");
const layout = @import("layout.zig");
const DrawBody = @import("share.zig").DrawBody;
const Body = @import("body.zig").Body;
const parts = @import("parts.zig");
const Angles = @import("gaze.zig").Angles;
const Gaze = @import("gaze.zig").Gaze;
const Expression = parts.Expression;
const Reach = parts.Gaze.Reach;
const rotation = math.rotation;

const blink_seconds = 0.2;
/// Whoever looks somewhere else entirely blinks on the way, in radians.
const jump_with_blink = 0.45;
/// Files say how far eyes turn for something right beside the head. By then people have turned the head, so eyes are at their end
/// sooner, in degrees.
const eyes_widest = 40;
/// Nobody sees less of a face than this.
const least = 0.004;

const Wanted = std.EnumArray(Expression, f32);

pub const Face = struct {
    weights: [parts.max_faces]f32 = @splat(0),
    /// The same after faces that take something from each other.
    shown: [parts.max_faces]f32 = @splat(0),
    next_blink: f32 = 2,

    pub fn step(self: *Face, body: *Body, look: DrawBody, dt: f32) void {
        var wanted: Wanted = .initFill(0);
        if (look.limp) {
            wanted.set(.blink, 1);
            turnEyes(body, .{ 0, 0 }, &wanted);
        } else {
            wanted.set(look.mood, 1);
            for (Expression.mouths, look.mouth) |mouth, amount| wanted.set(mouth, @max(wanted.get(mouth), amount));

            const gaze = &body.gaze;
            if (gaze.jumped > jump_with_blink) self.next_blink = @min(self.next_blink, body.clock);
            wanted.set(.blink, @max(wanted.get(.blink), self.blink(body.clock), lids(gaze)));
            wanted.set(.narrow, gaze.dazzled * 1.6 - 0.6);
            turnEyes(body, gaze.eyes, &wanted);
        }

        const faces = body.model.parts.faces;
        self.approach(faces, wanted, dt);
        self.share(faces);
    }

    /// Blinks come at uneven times. Lids fall faster than they rise.
    fn blink(self: *Face, clock: f32) f32 {
        if (clock > self.next_blink + blink_seconds) self.next_blink = clock + 1.2 + 4 * @abs(@sin(clock * 12.9898));
        const through = (clock - self.next_blink) / blink_seconds;
        if (through <= 0 or through >= 1) return 0;
        return if (through < 0.35) through / 0.35 else math.clamp((1 - through) / 0.5, 0, 1);
    }

    /// They follow the eyes down, and come together against the sun.
    fn lids(gaze: *const Gaze) f32 {
        const down = math.clamp(-gaze.eyes[1] / 0.45, 0, 1);
        const against_sun = math.clamp((gaze.dazzled - 0.6) / 0.4, 0, 1);
        return down * 0.22 + against_sun * 0.16;
    }

    /// `gaze` is to the left and up.
    fn turnEyes(body: *Body, gaze: Angles, wanted: *Wanted) void {
        const reach = body.model.parts.gaze;
        const side, const up = gaze;
        const to_left = side > 0;
        const upward = up > 0;
        const vertical = if (upward) becomes(up, reach.up) else becomes(up, reach.down);

        switch (reach.moves) {
            .faces => {
                wanted.set(if (to_left) .lookLeft else .lookRight, becomes(side, reach.outward));
                wanted.set(if (upward) .lookUp else .lookDown, vertical);
            },
            .bones => {
                const tilt = std.math.degreesToRadians(if (upward) vertical else -vertical);
                const sign: f32 = if (to_left) 1 else -1;
                const outward = std.math.degreesToRadians(becomes(side, reach.outward)) * sign;
                const inward = std.math.degreesToRadians(becomes(side, reach.inward)) * sign;
                body.turnBone(.leftEye, rotation.mul(rotation.ry(if (to_left) outward else inward), rotation.rx(tilt)));
                body.turnBone(.rightEye, rotation.mul(rotation.ry(if (to_left) inward else outward), rotation.rx(tilt)));
            },
        }
    }

    fn becomes(angle: f32, reach: Reach) f32 {
        const widest = math.clamp(reach.angle, 0.01, eyes_widest);
        return @min(1, std.math.radiansToDegrees(@abs(angle)) / widest) * reach.becomes;
    }

    fn approach(self: *Face, faces: []const parts.Face, wanted: Wanted, dt: f32) void {
        const soon = 1 - @exp(-dt * 25);
        const slowly = 1 - @exp(-dt * 2.5);
        const fading = 1 - @exp(-dt * 5);
        for (faces, self.weights[0..faces.len]) |face, *weight| {
            const goal = if (face.expression) |expression| wanted.get(expression) else 0;
            weight.* += (goal - weight.*) * switch (face.expression orelse .neutral) {
                .blink => 1,
                .lookUp, .lookDown, .lookLeft, .lookRight => 1,
                .narrow => slowly,
                // A mood comes at once and stays on the face for a moment.
                .happy, .angry, .sad, .relaxed, .surprised, .pained => if (goal > weight.*) soon else fading,
                else => soon,
            };
        }
    }

    /// Some moods already close the eyes or open the mouth, and must not be added to others that do.
    fn share(self: *Face, faces: []const parts.Face) void {
        var left: struct { blinking: f32 = 1, looking: f32 = 1, talking: f32 = 1 } = .{};
        for (faces, self.weights[0..faces.len]) |face, weight| {
            inline for (comptime std.meta.fieldNames(parts.Face.Takes)) |what| {
                const rest = &@field(left, what);
                switch (@field(face.takes, what)) {
                    .nothing => {},
                    .everything => if (weight > 0.01) {
                        rest.* = 0;
                    },
                    .as_much_as_it_shows => rest.* = @max(0, rest.* - weight),
                }
            }
        }

        for (faces, self.weights[0..faces.len], self.shown[0..faces.len]) |face, weight, *shown| {
            const part: f32 = if (face.expression) |expression| switch (expression) {
                .blink, .blinkLeft, .blinkRight => left.blinking,
                .lookUp, .lookDown, .lookLeft, .lookRight => left.looking,
                .aa, .ih, .ou, .ee, .oh => left.talking,
                else => 1,
            } else 1;
            shown.* = weight * part;
            if (face.all_or_nothing) shown.* = if (shown.* > 0.5) 1 else 0;
        }
    }

    /// How far the mouth is open, from 0 to 1.
    pub fn mouthOpen(self: *const Face, faces: []const parts.Face) f32 {
        var open: f32 = 0;
        for (faces, self.shown[0..faces.len]) |face, amount| open += face.opens_jaw * amount;
        return math.clamp(open, 0, 1);
    }

    /// The materials, with what the faces change about them.
    pub fn writeMaterials(self: *const Face, body: *const Body, out: []layout.Toon) void {
        const materials = body.model.parts.materials;
        @memcpy(out, materials);
        for (body.model.parts.faces, 0..) |face, i| {
            if (@abs(self.shown[i]) < least) continue;
            for (face.changes) |change| {
                const from = materials[change.material];
                const material = &out[change.material];
                switch (change.to) {
                    .uv => |to| move(&material.uv, .{ 0, 0, 1, 1 }, to, self.shown[i]),
                    inline else => |to, field| move(&@field(material, @tagName(field)), @field(from, @tagName(field)), to, self.shown[i]),
                }
            }
        }
    }

    fn move(out: anytype, from: @TypeOf(out.*), to: @TypeOf(out.*), weight: f32) void {
        for (out, from, to) |*value, a, b| value.* += (b - a) * weight;
    }

    /// How far each of the first points that faces can move has moved.
    pub fn addPoints(self: *const Face, body: *const Body, out: []layout.Soft) void {
        const end = body.model.first_soft + out.len;
        @memset(out, std.mem.zeroes(layout.Soft));
        for (body.model.parts.faces, 0..) |face, i| {
            const weight = self.shown[i];
            if (@abs(weight) < least) continue;
            for (face.moves) |point| {
                if (point.vertex >= end) break;
                const soft = &out[point.vertex - body.model.first_soft];
                inline for (0..3) |k| {
                    soft.position[k] += point.position[k] * weight;
                    soft.normal[k] += point.normal[k] * weight;
                }
            }
        }
    }
};
