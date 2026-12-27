//! What one picture may show of a map. The GPU looks at each thing by itself, but a city has more of them than it can look at, so tiles and
//! bunches of copies that nobody can see are left out before.
const std = @import("std");
const hot = @import("hot");
const math = @import("math");
const shaders = @import("shaders");
const Ball = @import("balls").Ball;
const Range = @import("cutting.zig").Range;
const View = @import("views").View;
const Way = @import("cutting.zig").Way;
const Thing = shaders.Thing;
const V3 = math.V3;

/// A tile is seen as from far away where a pixel shows at least so many metres.
const far_begins = 0.3;
/// Copies are small, so nobody misses their shadows further away.
const shadows_end = 70;

/// Which things of something are drawn in each way.
pub const Ranges = std.EnumArray(Way, Range);

/// A cell of a large map, as it is seen from near and from far away. Only from near its copies are there.
pub const Tile = struct { low: V3, high: V3, near: Ranges, far: Ranges, bunches: Range };

/// Copies that stand close together, in one level. Some of them are drawn where a pixel shows between `finest` and `coarsest` metres.
pub const Bunch = struct { way: Way, ball: Ball, finest: f32, coarsest: f32, things: Range };

pub const Shown = struct {
    things: []const Thing,
    /// Those that are drawn in the same way follow each other.
    always: Ranges,
    /// The rest of a large map.
    tiles: []const Tile,
    bunches: []const Bunch,

    /// Adds to `chosen`, and gives which of all that is in there is drawn in each way.
    pub const choose = hot.function("Shown.choose", chooseNow);

    fn chooseNow(self: *const Shown, gpa: std.mem.Allocator, frame: *const shaders.Frame, chosen: *std.ArrayList(Thing)) error{OutOfMemory}!Ranges {
        var ranges: Ranges = .initFill(.{});
        for (std.enums.values(Way)) |way| {
            const first = chosen.items.len;
            try chosen.appendSlice(gpa, self.thingsIn(self.always.get(way)));
            for (self.tiles) |*tile| {
                const is_near = pixelAt(frame, distanceTo(tile, frame.eye)) < far_begins;
                try chosen.appendSlice(gpa, self.thingsIn((if (is_near) tile.near else tile.far).get(way)));
                if (!is_near) continue;
                for (self.bunches[tile.bunches.first..][0..tile.bunches.count]) |*bunch| {
                    if (bunch.way == way and isSeen(bunch, frame)) try chosen.appendSlice(gpa, self.thingsIn(bunch.things));
                }
            }
            ranges.set(way, .{ .first = @intCast(first), .count = @intCast(chosen.items.len - first) });
        }
        return ranges;
    }

    fn thingsIn(self: *const Shown, range: Range) []const Thing {
        return self.things[range.first..][0..range.count];
    }
};

/// By the picture or by any map of shadows. shaders/seeing.slang says the same about each thing.
fn isSeen(bunch: *const Bunch, frame: *const shaders.Frame) bool {
    const far = math.length(bunch.ball.middle - @as(V3, frame.eye));
    const nearest = pixelAt(frame, @max(far - bunch.ball.radius, 0));
    const farthest = pixelAt(frame, far + bunch.ball.radius);
    const has_level = nearest < bunch.coarsest and farthest >= bunch.finest;
    if (has_level and (View{ .frame = frame }).sees(bunch.ball.middle, bunch.ball.radius) != null) return true;
    if (far - bunch.ball.radius > shadows_end) return false;

    for (1..1 + shaders.shadow_maps) |number| {
        const pixel = texelOf(frame, number - 1);
        if (pixel < bunch.finest or pixel >= bunch.coarsest) continue;
        if ((View{ .frame = frame, .number = @intCast(number) }).sees(bunch.ball.middle, bunch.ball.radius) != null) return true;
    }
    return false;
}

/// Metres that a pixel shows so far away.
fn pixelAt(frame: *const shaders.Frame, far: f32) f32 {
    return far * frame.tan_y * 2 / @as(f32, @floatFromInt(frame.drawn[1]));
}

fn texelOf(frame: *const shaders.Frame, map: usize) f32 {
    const sun = frame.suns[map];
    return 2 * frame.shadow_texel / math.length(V3{ sun[0], sun[4], sun[8] });
}

fn distanceTo(tile: *const Tile, eye: V3) f32 {
    return math.length(eye - @min(@max(eye, tile.low), tile.high));
}
