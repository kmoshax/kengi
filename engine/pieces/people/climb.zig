//! Hands and feet on a ladder. Each one holds on where it is while the body goes past it, and then goes two rungs further. A hand moves
//! together with the foot of the other side, so three always hold.
const std = @import("std");
const math = @import("math");
const share = @import("share.zig");
const Side = @import("steps.zig").Side;
const rotation = math.rotation;
const V3 = math.V3;

/// Which part of the time a hand or foot holds on.
const holding_part = 0.55;
/// Where a hand is when it holds on anew, above the feet of the body, and where a foot is. In metres.
const hand_high = 1.72;
const foot_high = 0.36;
const eye_high = 1.62;
/// How far a hand and a foot leave the ladder on the way to the next rung.
const hand_away = 0.05;
const foot_away = 0.07;
/// From the middle of the ladder to a foot.
const foot_aside = 0.1;
const rail_thick = 0.05;

pub const Climb = struct {
    ladder: share.Ladder = .{},
    /// From 0, not at all, to 1. It follows what the game says a little later.
    amount: f32 = 0,
    /// How far the feet are below the place of the body, which is the eye of somebody who sees only their own arms.
    feet_below: f32 = 0,

    pub fn follow(self: *Climb, look: share.DrawBody, dt: f32) void {
        if (look.climbs) self.ladder = look.ladder;
        self.feet_below = if (look.only_arms) eye_high else 0;
        const goal: f32 = if (look.climbs) 1 else 0;
        self.amount += (goal - self.amount) * (1 - @exp(-dt * 12));
        if (self.amount < 0.01 and !look.climbs) self.amount = 0;
    }

    /// Where the body turns, whose owner looks at `yaw`.
    pub fn facing(self: Climb, yaw: f32) f32 {
        return yaw + rotation.shortest(self.ladder.yaw - yaw) * self.amount;
    }

    /// Where a hand holds the rail of its side, as something upright that it closes around, when the body is so high. From the upper end
    /// on it stays there, while the body goes past.
    pub fn gripOf(self: Climb, side: Side, body: f32) share.Grip {
        const hold = self.holdOf(side.ahead() + 0.5, body - self.feet_below);
        const aside = -side.sign() * self.ladder.wide * 0.5;
        const above_middle = hold.height + hand_high - self.ladder.middle[1];
        return .{
            .place = .{ aside, @min(above_middle, self.ladder.long * 0.5), -hold.away * hand_away },
            .thick = rail_thick,
            .stands = std.math.pi / 2.0,
        };
    }

    /// Where the ground would be under a foot whose ball is on a rung.
    pub fn footAt(self: Climb, side: Side, body: f32, ball: f32) V3 {
        const hold = self.holdOf(side.ahead(), body);
        const from_middle: V3 = .{ -side.sign() * foot_aside, 0, ball + hold.away * foot_away };
        var place = @as(V3, self.ladder.middle) + rotation.turn(rotation.ry(self.ladder.yaw), from_middle);
        place[1] = hold.height + foot_high;
        return place;
    }

    const Hold = struct { height: f32, away: f32 };

    /// How high something holds on, which begins at the height of the body, and how far it is away from the ladder, from 0 to 1.
    fn holdOf(self: Climb, ahead: f32, feet: f32) Hold {
        const two_rungs = self.ladder.gap * 2;
        const gone = (feet - self.ladder.middle[1]) / two_rungs + ahead;
        const part = math.clamp((@mod(gone, 1) - holding_part) / (1 - holding_part), 0, 1);
        const risen = part * part * (3 - 2 * part);
        return .{
            .height = self.ladder.middle[1] + two_rungs * (@floor(gone) + risen - ahead),
            .away = @sin(part * std.math.pi),
        };
    }
};
