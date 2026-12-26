//! Places a camera beside something, where no wall stands between.
const std = @import("std");
const math = @import("math");
const Camera = @import("bridge").Camera;
const Shared = @import("bridge").Shared;
const V3 = math.V3;
const splat = math.splat;

const side_count = 8;
const pitch = -0.2;

/// Looks at that place, from as far away as it can.
pub fn cameraFor(shared: *Shared, at: V3, distance: f32) Camera {
    var best: usize = 0;
    var best_free: f32 = -1;
    for (0..side_count) |side| {
        const free = freeWay(shared, at, side, distance);
        if (free <= best_free) continue;
        best_free = free;
        best = side;
    }
    return cameraFrom(best, at, best_free);
}

/// Whoever looks from outside sees neither what lies over the picture of the player nor what the game does to it.
pub fn leaveEye(shared: *Shared) void {
    shared.overlay.clear();
    shared.lens = .{};
}

fn cameraFrom(side: usize, at: V3, free: f32) Camera {
    const yaw = yawOf(side);
    return .{ .position = at - math.aim(yaw, pitch) * splat(free * 0.9), .yaw = yaw, .pitch = pitch };
}

fn freeWay(shared: *Shared, at: V3, side: usize, distance: f32) f32 {
    const back = -math.aim(yawOf(side), pitch);
    return shared.ray(at + back * splat(0.1), back, distance);
}

fn yawOf(side: usize) f32 {
    return @as(f32, @floatFromInt(side)) * 2 * std.math.pi / side_count;
}

/// Goes along with one of the people.
pub const Companion = struct {
    slot: u32,
    side: ?usize = null,

    const distance = 3.2;
    /// It stays on its side for as long as it has that much room there.
    const enough = 1.6;

    /// Nothing while they are not in the picture.
    pub fn camera(self: *Companion, shared: *Shared) ?Camera {
        const people = &shared.pieces.people;
        const middle = for (people.bodies[0..people.body_count]) |*body| {
            if (body.key & 0xffff == self.slot) break @as(V3, body.feet) + V3{ 0, 1, 0 };
        } else return null;

        if (self.side) |side| {
            const free = freeWay(shared, middle, side, distance);
            if (free > enough) return cameraFrom(side, middle, free);
        }
        const found = cameraFor(shared, middle, distance);
        self.side = @intFromFloat(@round(found.yaw * side_count / (2 * std.math.pi)));
        return found;
    }
};
