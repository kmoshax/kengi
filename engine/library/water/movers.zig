//! Finds whoever moves in water, and lets each push it aside. Everything with `bounds` does: people, boats, and what fell in.
const std = @import("std");
const engine = @import("engine");
const math = @import("math");
const isDry = @import("water.zig").isDry;
const piece = @import("water");
const V2 = math.V2;
const V3 = math.V3;
const splat = math.splat;

const gravity = 9.81;

/// Whoever needs longer than this for one push moves too slowly to make waves.
const longest_pause = 1;

/// Nobody goes so far between two moments. They were put somewhere else.
const farthest_step = 10;

/// Between two pictures there can be next to no time. So little says nothing about how fast something goes.
const shortest_look = 0.04;

/// Two pictures can show the same moment, or a slightly earlier one when the server corrects the clock. Farther back is another match.
const clock_correction = 1;

const Mover = struct {
    life: u16 = 0,
    /// Where it was a moment ago, and where and when it pushed the last time.
    before: V3 = @splat(0),
    pushed_at: V3 = @splat(0),
    clock: f64 = 0,
    pushed_clock: f64 = 0,
    is_wet: bool = false,
    trail: piece.Trail = .none,
};

pub const All = [most]Mover;
const most: usize = total: {
    var sum = 0;
    for (engine.entities) |Known| sum += Known.max;
    break :total sum;
};
/// Who was where a moment ago.
pub var movers: All = @splat(.{});

/// Every entity as it is now in the world where somebody looks.
pub fn follow(share: *piece.Share, clock: f64) void {
    comptime var first = 0;
    inline for (engine.entities) |Known| {
        const pool = engine.current.others.pool(Known);
        for (&pool.places, movers[first..][0..Known.max], 0..) |*place, *mover, slot| {
            if (!place.isThere()) {
                mover.life = 0;
                continue;
            }
            const box = engine.boundsOf(Known, pool.at(slot)) orelse continue;
            move(share, mover, place.life, @floatCast(box.center), @floatCast(box.size), clock);
        }
        first += Known.max;
    }
}

fn move(share: *piece.Share, mover: *Mover, life: u16, center: V3, size: V3, clock: f64) void {
    const passed: f32 = @floatCast(clock - mover.clock);
    const is_known = mover.life == life and passed > -clock_correction;
    if (is_known and passed < shortest_look) return;

    const is_same = is_known and math.length(center - mover.before) < farthest_step;
    const was_wet = is_same and mover.is_wet;
    const fell = if (is_same) (mover.before[1] - center[1]) / passed else 0;
    mover.life = life;
    mover.before = center;
    mover.clock = clock;

    const bottom = center[1] - size[1] / 2;
    const look = share.lookAt(center);
    mover.is_wet = look != null and bottom < share.levelOf(look.?, center, clock) + look.?.height * 1.5 and isWet(share, center, bottom, clock);
    if (!mover.is_wet) return;

    const wide = @sqrt(size[0] * size[2]) / 2;
    if (!was_wet) {
        mover.trail = .none;
        if (is_same) mover.trail = splash(share, .none, center, wide, fell, clock);
        return begin(mover, center, clock);
    }

    const pause: f32 = @floatCast(clock - mover.pushed_clock);
    const surface = share.surfaceOfWaves(center, clock);
    // Only the way across the water counts. Whoever bobs up and down in their own waves would make them higher and higher.
    const way = onMap(center - mover.pushed_at - surface.flow * splat(pause));
    const far = math.length(way);
    if (far < wide) {
        if (pause > longest_pause) begin(mover, center, clock);
        return;
    }

    // Water flows back into what is deep and narrow, and hardly notices what is far below.
    const below = @max(0, surface.height - bottom - size[1]);
    const deep = wide * (1 - @exp(-(surface.height - bottom - below) / wide)) * @exp(-below / wide);
    const pace = @sqrt(gravity / wide);
    mover.trail = share.pushes.add(mover.trail, .{
        .place = onMap(center),
        .size = wide,
        .depth = deep * filled * pause * pace * wakeOf(far / pause, wide),
        .way = way / @as(V2, @splat(pause)),
        .air = airAt(far / pause) * churned(wide) * @exp(-below / wide),
    }, piece.inPeriod(clock));
    begin(mover, center, clock);
}

/// How much of a wake something of that size leaves at that speed, from 0 to 1. The waves that keep up with it are `speed * speed / gravity`
/// long for each radian. When that is less than its own size, they cancel each other out along it.
fn wakeOf(speed: f32, size: f32) f32 {
    const sizes = gravity * size / (speed * speed);
    return @exp(-sizes * sizes / 2);
}

/// A push is round, and what pushes is a box as wide as two of its sizes: the part of its depth that is left when both hold as much.
const filled = 2.0 / std.math.pi;

fn begin(mover: *Mover, center: V3, clock: f64) void {
    mover.pushed_at = center;
    mover.pushed_clock = clock;
}

fn isWet(share: *const piece.Share, center: V3, bottom: f32, clock: f64) bool {
    if (share.surfaceOfWaves(center, clock).height < bottom) return false;
    return !isDry(.{ center[0], bottom, center[2] }, clock);
}

/// Whatever falls into water throws it aside at once.
pub fn splash(share: *piece.Share, trail: piece.Trail, center: V3, wide: f32, speed: f32, clock: f64) piece.Trail {
    if (speed < 1) return trail;
    // The water closes above whatever goes in deeper, and no wave stays up that is steeper.
    const steepest = 0.5;
    const depth = @min(speed * @sqrt(wide / gravity) * filled * 0.5, wide * steepest);
    return share.pushes.add(trail, .{ .place = onMap(center), .size = wide, .depth = depth, .air = airAt(speed) }, piece.inPeriod(clock));
}

/// Whoever wades is too narrow to break the waves around them, unlike a ship.
fn churned(wide: f32) f32 {
    const wide_enough = 0.9;
    return @min(wide / wide_enough, 1);
}

/// Slow things slip through water without a bubble.
fn airAt(speed: f32) f32 {
    const part = math.clamp((speed - 1.2) / 3.3, 0, 1);
    return part * part * (3 - 2 * part);
}

fn onMap(place: V3) V2 {
    return .{ place[0], place[2] };
}
