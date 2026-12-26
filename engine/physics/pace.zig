const std = @import("std");
const math = @import("math");

/// How time passes inside one step. It is cut into short parts, because many short parts with one round of corrections each hold
/// joints and piles much better than one long part with many rounds.
pub const Pace = struct {
    parts: u32,
    /// How long one part is.
    seconds: f32,
    contact: Soft,
    /// What does not move can push harder without anything shaking.
    ground: Soft,
    joint: Soft,

    /// First speeds are chosen so that mistakes in position go away. After moving, `settle` takes out the speed that came from that.
    pub const Round = enum { correct, settle };

    /// So many parts in a second are enough, however many steps there are in it. A longer step is less exact.
    const parts_each_second = 960;
    const most_parts = 16;

    pub fn of(step: f32) Pace {
        const wanted = @ceil(step * parts_each_second - 0.01);
        const parts: u32 = @intFromFloat(std.math.clamp(wanted, 1, most_parts));
        const seconds = step / @as(f32, @floatFromInt(parts));
        const fastest = 0.25 / seconds;
        return .{
            .parts = parts,
            .seconds = seconds,
            .contact = .init(@min(60, fastest), 10, seconds),
            .ground = .init(@min(120, fastest), 10, seconds),
            .joint = .init(fastest, 2, seconds),
        };
    }
};

/// Behaves like a spring with a damper, and stays calm however stiff it is.
pub const Soft = struct {
    /// How much of a mistake goes away in a second.
    haste: f32,
    /// How much of the impulse that would be needed is given.
    strength: f32,
    /// How much of the impulse given so far is taken back.
    forgets: f32,

    /// `swings` in a second when nothing damps it. With a `damping` of 1 or more it does not swing at all.
    fn init(swings: f32, damping: f32, seconds: f32) Soft {
        const pull = 2 * std.math.pi * swings;
        const brake = 2 * damping + seconds * pull;
        const both = seconds * pull * brake;
        return .{ .haste = pull / brake, .strength = both / (1 + both), .forgets = 1 / (1 + both) };
    }

    /// What an impulse must become so that `mistake`, which grows with `speed`, goes away. It goes no faster than `fastest`.
    pub fn correct(self: Soft, round: Pace.Round, impulse: f32, weight: f32, speed: f32, mistake: f32, fastest: f32) f32 {
        if (round == .settle) return impulse - weight * speed;
        const way_back = math.clamp(mistake * self.haste, -fastest, fastest);
        return impulse * (1 - self.forgets) - weight * self.strength * (speed + way_back);
    }
};
