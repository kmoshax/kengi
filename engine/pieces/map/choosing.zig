//! What one picture may show of a map. The GPU looks at each thing by itself, but a city has more of them than it can look at, so tiles and
//! bunches of copies that nobody can see are left out before.
const std = @import("std");
const math = @import("math");
const shaders = @import("shaders");
const drawing = @import("drawing");
const Bunch = @import("map_cutting").Bunch;
const Tile = @import("map_cutting").Tile;
const Way = @import("map_cutting").Way;
const Mesh = @import("mesh.zig").Mesh;
const V3 = math.V3;
const View = drawing.View;

pub const Chosen = std.EnumArray(Way, drawing.Things.Range);

/// A tile is seen as from far away where a pixel shows at least so many metres.
const far_begins = 0.3;
/// Copies are small, so nobody misses their shadows further away.
const shadows_end = 70;

pub fn choose(mesh: *const Mesh, shot: *const drawing.Shot) !Chosen {
    const is_near = shot.room.take(bool, mesh.tiles.len) orelse return error.NoRoom;
    for (mesh.tiles, is_near.items) |tile, *near| near.* = pixelAt(shot.frame, distanceTo(tile, shot.frame.eye)) < far_begins;

    var chosen: Chosen = .initFill(.{});
    for (std.enums.values(Way)) |way| {
        const first = shot.things.count();
        const always = mesh.ranges.get(way);
        _ = try shot.things.add(mesh.things[always.first..][0..always.count]);
        for (mesh.tiles, is_near.items) |*tile, near| {
            const range = (if (near) tile.near else tile.far).get(way);
            _ = try shot.things.add(mesh.things[range.first..][0..range.count]);
        }
        for (mesh.bunches) |*bunch| {
            if (bunch.way != way or !is_near.items[bunch.tile] or !isSeen(bunch, shot.frame)) continue;
            _ = try shot.things.add(mesh.things[bunch.things.first..][0..bunch.things.count]);
        }
        chosen.set(way, shot.things.since(first));
    }
    return chosen;
}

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

fn distanceTo(tile: Tile, eye: V3) f32 {
    return math.length(eye - @min(@max(eye, tile.low), tile.high));
}
