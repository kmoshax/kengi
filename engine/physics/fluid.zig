//! What water, or anything else that flows, does to a body in it: it lifts, it brakes, and it carries along.
const std = @import("std");
const math = @import("math");
const Form = @import("form.zig").Form;
const Mover = @import("mover.zig").Mover;
const V3 = math.V3;
const splat = math.splat;

/// The fluid at one place. Its surface counts as flat there.
pub const Fluid = struct {
    /// A point of the surface, and the way out of it.
    surface: V3,
    away: V3,
    /// Where it goes, in metres per second.
    flow: V3,
    /// Kilograms in a cubic metre. Fresh water has 1000.
    density: f32,

    pub fn depth(self: *const Fluid, place: V3) f32 {
        return math.dot(self.surface - place, self.away);
    }
};

/// The world is asked once for so many metres of a body, and for no more than so many pieces of each side.
const piece_length = 1.6;
const most_pieces = 6;

/// How much of its difference to the fluid a body loses in each second when it is slow. Waves that it makes itself take that away.
const slow_brake: V3 = .{ 0.4, 2.2, 0.4 };

/// The same for each metre per second, for something one metre long.
const fast_brake = 0.5;

/// How much of a body is in the fluid, from 0 to 1. `world.fluid(place)` gives the `Fluid` of a place, or null.
pub fn carry(mover: *Mover, form: Form, world: anytype, gravity: V3, seconds: f32) f32 {
    const size = (@as(V3, form.half) + splat(form.radius)) * splat(2);
    const pieces = std.math.clamp(@ceil(size / splat(piece_length)), splat(1), splat(most_pieces));
    const count: [3]usize = .{ @intFromFloat(pieces[0]), @intFromFloat(pieces[1]), @intFromFloat(pieces[2]) };

    var inside: f32 = 0;
    for (0..count[0]) |x| for (0..count[1]) |y| for (0..count[2]) |z| {
        const middle = (placeOf(.{ x, y, z }) / pieces - splat(0.5)) * size;
        const fluid: Fluid = world.fluid(mover.position + mover.turned.apply(middle)) orelse continue;
        inside += carryPiece(mover, size, middle, size / pieces, &fluid, gravity, seconds);
    };
    return inside / @reduce(.Mul, pieces);
}

fn placeOf(index: [3]usize) V3 {
    return .{ @as(f32, @floatFromInt(index[0])) + 0.5, @as(f32, @floatFromInt(index[1])) + 0.5, @as(f32, @floatFromInt(index[2])) + 0.5 };
}

/// Each piece has eight corners, so that it turns upright when it leans.
fn carryPiece(mover: *Mover, size: V3, middle: V3, piece: V3, fluid: *const Fluid, gravity: V3, seconds: f32) f32 {
    const corner = piece * splat(0.5);
    const volume = @reduce(.Mul, corner);
    const mass = volume / @reduce(.Mul, size) / mover.inverse_mass;
    // How much higher the top of a corner is than its bottom.
    const tall = @reduce(.Add, @abs(mover.turned.applyBack(fluid.away)) * corner);

    var inside: f32 = 0;
    for (0..8) |number| {
        const side: V3 = .{ sideOf(number, 0), sideOf(number, 1), sideOf(number, 2) };
        const arm = mover.turned.apply(middle + side * piece * splat(0.25));
        const share = std.math.clamp(fluid.depth(mover.position + arm) / tall + 0.5, 0, 1);
        if (share == 0) continue;
        inside += share / 8;

        const held = fluid.density * volume * share;
        mover.push(arm, fluid.away * splat(math.length(gravity) * held * seconds));

        const differs = mover.turned.applyBack(mover.velocityAt(arm) - fluid.flow);
        const brakes = (slow_brake + splat(fast_brake * math.length(differs)) / size) * splat(held * seconds);
        // Never more than all of it, however short the step.
        mover.push(arm, mover.turned.apply(-differs * splat(mass) * brakes / (brakes + splat(mass))));
    }
    return inside;
}

fn sideOf(number: usize, axis: u2) f32 {
    return if (number >> axis & 1 == 0) -1 else 1;
}
