//! Blinking, talking, moods, and where the eyes look.
const std = @import("std");
const math = @import("math");
const layout = @import("layout.zig");
const DrawBody = @import("share.zig").DrawBody;
const Body = @import("body.zig").Body;
const parts = @import("parts.zig");
const Expression = parts.Expression;
const Reach = parts.Gaze.Reach;
const rotation = math.rotation;
const V3 = math.V3;

const blink_seconds = 0.14;
/// Nobody sees less of a face than this.
const least = 0.004;

const Wanted = std.EnumArray(Expression, f32);

pub const Face = struct {
    weights: [parts.max_faces]f32 = @splat(0),
    /// The same after faces that take something from each other.
    shown: [parts.max_faces]f32 = @splat(0),
    next_blink: f32 = 2,

    pub fn step(self: *Face, body: *Body, look: DrawBody, eye: V3, dt: f32) void {
        var wanted: Wanted = .initFill(0);
        const asleep = look.lying > 0.5;
        if (asleep) {
            wanted.set(.blink, 1);
        } else {
            wanted.set(.blink, self.blink(body.clock));
            if (std.enums.fromInt(Expression, look.mood)) |mood| wanted.set(mood, 1);
            wanted.set(.aa, @max(wanted.get(.aa), look.talk));
        }
        turnEyes(body, if (asleep) ahead(body.clock) else lookAt(body, look, eye), &wanted);

        const faces = body.model.parts.faces;
        self.approach(faces, wanted, dt);
        self.share(faces);
    }

    /// Blinks come at uneven times.
    fn blink(self: *Face, clock: f32) f32 {
        if (clock > self.next_blink + blink_seconds) self.next_blink = clock + 1.5 + 3.5 * @abs(@sin(clock * 12.9898));
        const through = (clock - self.next_blink) / blink_seconds;
        if (through <= 0 or through >= 1) return 0;
        return @min(1, 2.4 * (1 - @abs(2 * through - 1)));
    }

    /// Radians to the left and up.
    const Gaze = struct { side: f32, up: f32 };

    fn ahead(clock: f32) Gaze {
        return .{ .side = @sin(clock * 0.45) * 0.10, .up = 0 };
    }

    /// At whoever is watching, if they are in front and near.
    fn lookAt(body: *const Body, look: DrawBody, eye: V3) Gaze {
        const head: V3 = .{ 0, body.model.tall * body.model.scale * 0.93, 0 };
        const to = rotation.turn(rotation.ry(-body.yaw), eye - (body.feet + head));
        const in_front = math.length(to) < 7 and to[2] < -0.3;
        if (!in_front) return ahead(body.clock);

        const height = std.math.atan2(to[1], @sqrt(to[0] * to[0] + to[2] * to[2]));
        return .{
            .side = math.clamp(std.math.atan2(-to[0], -to[2]), -0.6, 0.6),
            .up = math.clamp(height - look.pitch * 0.9, -0.4, 0.4),
        };
    }

    fn turnEyes(body: *Body, gaze: Gaze, wanted: *Wanted) void {
        const reach = body.model.parts.gaze;
        const to_left = gaze.side > 0;
        const upward = gaze.up > 0;
        const vertical = if (upward) becomes(gaze.up, reach.up) else becomes(gaze.up, reach.down);

        switch (reach.moves) {
            .faces => {
                wanted.set(if (to_left) .lookLeft else .lookRight, becomes(gaze.side, reach.outward));
                wanted.set(if (upward) .lookUp else .lookDown, vertical);
            },
            .bones => {
                const tilt = std.math.degreesToRadians(if (upward) vertical else -vertical);
                const sign: f32 = if (to_left) 1 else -1;
                const outward = std.math.degreesToRadians(becomes(gaze.side, reach.outward)) * sign;
                const inward = std.math.degreesToRadians(becomes(gaze.side, reach.inward)) * sign;
                body.turnBone(.leftEye, rotation.mul(rotation.ry(if (to_left) outward else inward), rotation.rx(tilt)));
                body.turnBone(.rightEye, rotation.mul(rotation.ry(if (to_left) inward else outward), rotation.rx(tilt)));
            },
        }
    }

    fn becomes(angle: f32, reach: Reach) f32 {
        return @min(1, std.math.radiansToDegrees(@abs(angle)) / @max(reach.angle, 0.01)) * reach.becomes;
    }

    fn approach(self: *Face, faces: []const parts.Face, wanted: Wanted, dt: f32) void {
        const soon = 1 - @exp(-dt * 25);
        for (faces, self.weights[0..faces.len]) |face, *weight| {
            const goal = if (face.expression) |expression| wanted.get(expression) else 0;
            const at_once = face.expression == .blink;
            weight.* += (goal - weight.*) * (if (at_once) 1 else soon);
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

    /// The materials, with what the faces change about them.
    pub fn writeMaterials(self: *const Face, body: *const Body, out: []layout.Toon) void {
        const materials = body.model.parts.materials;
        @memcpy(out, materials);
        for (body.model.parts.faces, 0..) |face, i| {
            if (self.shown[i] < least) continue;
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

    /// How far each point in the soft range has moved.
    pub fn writePoints(self: *const Face, body: *const Body, out: []layout.Soft) void {
        @memset(out, std.mem.zeroes(layout.Soft));
        for (body.model.parts.faces, 0..) |face, i| {
            const weight = self.shown[i];
            if (weight < least) continue;
            for (face.moves) |point| {
                const soft = &out[point.vertex - body.model.first_soft];
                inline for (0..3) |k| {
                    soft.position[k] += point.position[k] * weight;
                    soft.normal[k] += point.normal[k] * weight;
                }
            }
        }
    }
};
