//! How somebody makes themself smaller: back and knees bend until the eyes are as low as the game says.
const math = @import("math");
const Bone = @import("parts.zig").Bone;
const DrawBody = @import("share.zig").DrawBody;
const Model = @import("model.zig").Model;
const rotation = math.rotation;
const V3 = math.V3;

/// How far the back leans ahead for each metre, in radians.
const leans = 0.8;
/// Nobody gets lower than this part of their legs.
const lowest = 0.75;

/// How much of a lean the lower back takes, and how much of it the neck takes back, so that the head stays upright.
pub const by_spine = 0.6;
pub const by_neck = 0.5;

pub const Bow = struct {
    /// How much lower the eyes are than those of somebody who stands upright, in metres.
    lowered: f32 = 0,

    pub fn arrive(self: *Bow, model: *const Model, look: DrawBody) void {
        self.lowered = wanted(model, look);
    }

    pub fn follow(self: *Bow, model: *const Model, look: DrawBody, dt: f32) void {
        self.lowered += (wanted(model, look) - self.lowered) * (1 - @exp(-dt * 12));
    }

    pub fn isThere(self: Bow, model: *const Model, look: DrawBody) bool {
        return @abs(wanted(model, look) - self.lowered) < 0.01;
    }

    pub fn lean(self: Bow) f32 {
        return self.lowered * leans;
    }

    /// Where the hips go in the space of the model. The knees do what the back leaves to them, and whoever leans ahead sits back.
    pub fn hips(self: Bow, model: *const Model) V3 {
        const by_back = self.movedByBack(model);
        return .{ 0, -self.lowered / model.scale - by_back[1], -by_back[2] * 0.5 };
    }

    /// Where the back alone brings the eyes.
    fn movedByBack(self: Bow, model: *const Model) V3 {
        const joints = [_]struct { bone: Bone, leans: f32 }{
            .{ .bone = .spine, .leans = by_spine },
            .{ .bone = .chest, .leans = 1 - by_spine },
            .{ .bone = .neck, .leans = -by_neck },
            .{ .bone = .head, .leans = by_neck - 1 },
        };
        var moved: V3 = @splat(0);
        var below = model.rest[model.node(.spine).?].p;
        var leaned: f32 = 0;
        for (joints) |joint| {
            const place = model.rest[model.node(joint.bone) orelse continue].p;
            moved += rotation.turn(rotation.rx(-self.lean() * leaned), place - below) - (place - below);
            below = place;
            leaned += joint.leans;
        }
        return moved;
    }
};

fn wanted(model: *const Model, look: DrawBody) f32 {
    if (look.eyes == 0) return 0;
    return math.clamp(upright(model) - look.eyes, 0, model.legs * model.scale * lowest);
}

/// How high the eyes of somebody are who stands upright, in metres.
fn upright(model: *const Model) f32 {
    const head = model.rest[model.node(.head).?];
    return (head.p + rotation.turn(head.q, model.sees_from))[1] * model.scale;
}
