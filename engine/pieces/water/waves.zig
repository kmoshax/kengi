//! Many waves at once, each with its own length, way and height. Whoever has this list and a clock knows where the surface is, so
//! the server, every player and the GPU agree without a word.
//!
//! Each group of waves fits into a square and repeats there (Tessendorf, "Simulating Ocean Water"). The GPU works out one square of
//! each group. The squares are turned and sized so that all of them together repeat nowhere in sight.
const std = @import("std");
const math = @import("math");
const layout = @import("layout.zig");
const V2 = math.V2;
const V3 = math.V3;

const in_group = layout.waves_in_group;
const count = layout.group_count * in_group;

/// Everything begins again after so many seconds, so that the clock stays exact however long a match goes on.
pub const period = 256;
const gravity = 9.81;

/// From one crest to the next, for waves that are one metre high.
const longest_for_height = 30;
const shortest_peak = 8;

/// Where the wind blows to.
const wind_angle = 0.7;
pub const wind: V2 = .{ @cos(wind_angle), @sin(wind_angle) };

/// How steep all waves of about the same length are together (Phillips).
const steepness = 0.0081;

const Group = struct {
    /// The side of its square, and its waves, all counted in the longest waves that are common.
    side: f32,
    longest: f32,
    shortest: f32,
    /// How the square is turned.
    turn: f32,
    /// How far its waves stray from the wind.
    spread: f32,
};

const groups = [layout.group_count]Group{
    .{ .side = 10.3, .longest = 1.6, .shortest = 0.27, .turn = 0.35, .spread = 1.1 },
    .{ .side = 2.37, .longest = 0.27, .shortest = 0.06, .turn = -0.58, .spread = 1.5 },
    .{ .side = 0.53, .longest = 0.06, .shortest = 0.0135, .turn = 1.12, .spread = 2.2 },
    .{ .side = 0.121, .longest = 0.0135, .shortest = 0.003, .turn = 0.13, .spread = 3.1 },
};

pub const Waves = extern struct {
    /// Radians for each metre along x and along z.
    along_x: [count]f32,
    along_z: [count]f32,
    /// From the middle to the crest.
    height: [count]f32,
    /// Radians each second.
    pace: [count]f32,
    start: [count]f32,

    /// Where each group repeats.
    groups: [layout.group_count]layout.Square,

    /// Metres from crest to crest, where most of the height is.
    fn peakFor(height: f32) f32 {
        return @max(height * longest_for_height, shortest_peak);
    }

    /// Seconds from crest to crest of those.
    pub fn pauseFor(height: f32) f32 {
        return @sqrt(std.math.tau * peakFor(height) / gravity);
    }

    /// `height` is from trough to crest, of the large waves.
    pub fn init(height: f32) Waves {
        const peak = peakFor(height);
        var self: Waves = undefined;
        var random: std.Random.DefaultPrng = .init(11);
        for (groups, 0..) |group, number| self.fill(number, group, peak, random.random());
        self.scaleTo(height);
        return self;
    }

    fn fill(self: *Waves, number: usize, group: Group, peak: f32, random: std.Random) void {
        const side = group.side * peak;
        const axis: V2 = .{ @cos(group.turn), @sin(group.turn) };
        const other: V2 = .{ -axis[1], axis[0] };
        self.groups[number] = .{ .axis = axis, .side = side };

        const step = std.math.tau / side;
        const share = @log(group.longest / group.shortest) / in_group;
        for (0..in_group) |place| {
            const index = number * in_group + place;
            const part = (@as(f32, @floatFromInt(place)) + random.float(f32)) / in_group;
            const wanted = std.math.tau / (peak * group.longest * std.math.pow(f32, group.shortest / group.longest, part));
            const stray = random.float(f32) + random.float(f32) - 1;
            const angle = wind_angle + stray * group.spread - group.turn;

            // Only whole numbers of waves fit into the square.
            const across = @round(V2{ @cos(angle), @sin(angle) } * @as(V2, @splat(wanted / step)));
            const way = (axis * @as(V2, @splat(across[0])) + other * @as(V2, @splat(across[1]))) * @as(V2, @splat(step));
            const length = math.length(way);
            const above_peak = std.math.tau / peak / length;

            self.along_x[index] = way[0];
            self.along_z[index] = way[1];
            self.height[index] = @sqrt(steepness * share * @exp(-1.25 * above_peak * above_peak)) / length;
            self.pace[index] = wholeTurns(@sqrt(gravity * length));
            self.start[index] = random.float(f32) * std.math.tau;
        }
    }

    /// The nearest pace that comes back to its beginning after one period.
    fn wholeTurns(pace: f32) f32 {
        const slowest = std.math.tau / @as(f32, period);
        return @round(pace / slowest) * slowest;
    }

    /// Waves count as high as four times their usual distance from the middle.
    fn scaleTo(self: *Waves, height: f32) void {
        var squares: f32 = 0;
        for (self.height) |own| squares += own * own * 0.5;
        const factor = height / (4 * @sqrt(squares));
        for (&self.height) |*own| own.* *= factor;
    }

    /// Where in its turn each wave is at this moment.
    pub fn turnOf(self: *const Waves, index: usize, time: f32) f32 {
        return @mod(self.start[index] - self.pace[index] * time, std.math.tau);
    }

    pub const Water = struct { height: f32, slope: V2, flow: V3 };

    /// The water over a place, where so much of the waves arrives.
    pub fn at(self: *const Waves, place: V2, share: f32, time: f32) Water {
        const part: V2 = @splat(share);

        // Waves also move the water aside. So look for the water that is over this place now.
        var from = place;
        for (0..3) |_| from = place - self.sum(from, time).aside * part;

        const here = self.sum(from, time);
        return .{
            .height = here.height * share,
            .slope = here.slope * part / @as(V2, @splat(@max(1 - here.squeeze * share, 0.35))),
            .flow = here.flow * math.splat(share),
        };
    }

    const Sum = struct { height: f32, aside: V2, slope: V2, squeeze: f32, flow: V3 };

    /// What all waves that lift something do to the water that would be here without them.
    fn sum(self: *const Waves, from: V2, time: f32) Sum {
        const wide = 8;
        const Many = @Vector(wide, f32);
        const sharp: Many = @splat(layout.sharpness);

        var height: Many = @splat(0);
        var aside: [2]Many = @splat(@splat(0));
        var slope: [2]Many = @splat(@splat(0));
        var squeeze: Many = @splat(0);
        var flow: [3]Many = @splat(@splat(0));

        var first: usize = 0;
        while (first < layout.lifting_groups * in_group) : (first += wide) {
            const x: Many = self.along_x[first..][0..wide].*;
            const z: Many = self.along_z[first..][0..wide].*;
            const pace: Many = self.pace[first..][0..wide].*;
            const start: Many = self.start[first..][0..wide].*;
            const own: Many = self.height[first..][0..wide].*;
            const length = @sqrt(x * x + z * z);

            const turn = x * @as(Many, @splat(from[0])) + z * @as(Many, @splat(from[1])) + start - pace * @as(Many, @splat(time));
            const sine, const cosine = sineAndCosine(wide, turn);
            const up = own * cosine;
            const forth = own * sine;

            height += up;
            squeeze += up * length * sharp;
            for ([2]Many{ x, z }, 0..) |along, axis| {
                aside[axis] -= forth * along / length * sharp;
                slope[axis] -= forth * along;
                flow[axis * 2] += up * pace * along / length * sharp;
            }
            flow[1] += forth * pace;
        }
        return .{
            .height = @reduce(.Add, height),
            .aside = .{ @reduce(.Add, aside[0]), @reduce(.Add, aside[1]) },
            .slope = .{ @reduce(.Add, slope[0]), @reduce(.Add, slope[1]) },
            .squeeze = @reduce(.Add, squeeze),
            .flow = .{ @reduce(.Add, flow[0]), @reduce(.Add, flow[1]), @reduce(.Add, flow[2]) },
        };
    }
};

/// All waves are where they were a period ago, so nobody needs to know more of the clock than this.
pub fn inPeriod(clock: f64) f32 {
    return @floatCast(@mod(clock, period));
}

/// Of many angles at once, because `@sin` works on one after the other.
fn sineAndCosine(comptime wide: usize, angle: @Vector(wide, f32)) [2]@Vector(wide, f32) {
    const Many = @Vector(wide, f32);
    const Whole = @Vector(wide, i32);
    const one: Many = @splat(1);

    const quarters = @round(angle * @as(Many, @splat(2.0 / std.math.pi)));
    const rest = angle - quarters * @as(Many, @splat(std.math.pi / 2.0));
    const square = rest * rest;
    const sine = rest * (one - square * (one - square * (one - square / @as(Many, @splat(42))) / @as(Many, @splat(20))) / @as(Many, @splat(6)));
    const cosine = one - square * (one - square * (one - square / @as(Many, @splat(30))) / @as(Many, @splat(12))) / @as(Many, @splat(2));

    const quarter: Whole = @intFromFloat(quarters);
    const is_swapped = quarter & @as(Whole, @splat(1)) != @as(Whole, @splat(0));
    const sine_is_below = quarter & @as(Whole, @splat(2)) != @as(Whole, @splat(0));
    const cosine_is_below = quarter + @as(Whole, @splat(1)) & @as(Whole, @splat(2)) != @as(Whole, @splat(0));
    const sines = @select(f32, is_swapped, cosine, sine);
    const cosines = @select(f32, is_swapped, sine, cosine);
    return .{ @select(f32, sine_is_below, -sines, sines), @select(f32, cosine_is_below, -cosines, cosines) };
}
