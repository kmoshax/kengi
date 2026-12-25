//! Finds how a sound gets from where it is to the ear.
const std = @import("std");
const math = @import("math");
const most_ways = @import("mixer.zig").most_ways;
const Way = @import("mixer.zig").Way;
const Ways = @import("mixer.zig").Ways;
const mirrored = @import("surroundings.zig").mirrored;
const stuffs = @import("stuffs.zig");
const units = @import("units.zig");
const Bands = units.Bands;
const World = @import("world.zig").World;
const Hit = @import("physics").Hit;
const V3 = math.V3;
const splat = math.splat;

/// What a way stands for. Echoes have the number of their wall, which is higher.
const straight = 1;
const around = 2;
const first_wall = 16;

/// Places in the list of ways. All others are for echoes.
const echoes_from = 2;

const looks = 48;
/// Corners that are tried for one sound. A good one is remembered, so the next search begins with it.
const tries = 40;
/// Metres to a wall that may send an echo back.
const reach = 120;
/// Metres to a corner that a sound may bend around.
const farthest_corner = 30;
/// A wall is counted as thick as this at most, in metres. What takes longer is several walls with air between them.
const thickest = 0.8;

/// A wall that can be seen from the ear.
const Seen = struct { place: V3, way: V3, hit: Hit };

/// One flat wall. The key is the same for every place on it.
const Wall = struct { key: u32, place: V3, out: V3, left: Bands };

pub const Finder = struct {
    world: World,
    ear: V3 = @splat(std.math.inf(f32)),
    seen: [looks]Seen = undefined,
    seen_count: usize = 0,
    walls: [looks]Wall = undefined,
    wall_count: usize = 0,
    /// Where the search for a corner goes on the next time.
    next_corner: usize = 0,

    /// Looks around from a new place. Nothing is done while the ear stays where it is.
    pub fn stand(self: *Finder, ear: V3) void {
        const barely_moved = 0.15;
        if (math.length(ear - self.ear) < barely_moved) return;
        self.ear = ear;
        self.seen_count = 0;
        self.wall_count = 0;
        for (0..looks) |number| {
            const way = evenly(number);
            const hit = self.world.hit(ear, way, reach) orelse continue;
            self.seen[self.seen_count] = .{ .place = ear + way * splat(hit.distance), .way = way, .hit = hit };
            self.seen_count += 1;
            const place = self.ear + way * splat(hit.distance);
            const left = @sqrt((splat(1) - @as(V3, stuffs.swallowed(hit.stuff))) * splat(mirrored));
            self.addWall(.{ .key = keyOf(place, hit.out), .place = place, .out = hit.out, .left = left });
        }
    }

    fn addWall(self: *Finder, wall: Wall) void {
        for (self.walls[0..self.wall_count]) |known| if (known.key == wall.key) return;
        self.walls[self.wall_count] = wall;
        self.wall_count += 1;
    }

    /// `before` is what was found last time, so that every way keeps its place in the list. Who is in a hurry only looks whether those
    /// corners and walls are still good.
    pub fn waysFrom(self: *Finder, from: V3, before: *const Ways, is_in_hurry: bool) Ways {
        var ways: Ways = @splat(.{});
        const distance = math.length(from - self.ear);
        if (distance < 0.05 or self.world.isFree(self.ear, from)) {
            ways[0] = .{ .key = straight, .from = from, .left = units.airOver(distance) };
        } else {
            ways[0] = self.through(from, distance);
            ways[1] = self.bent(from, distance, before[1], if (is_in_hurry) 0 else tries);
        }
        self.addEchoes(from, before, &ways, is_in_hurry);
        return ways;
    }

    /// Heavy walls and high pitches let little through (the law of mass: 6 dB for twice of either).
    fn through(self: *const Finder, from: V3, distance: f32) Way {
        const way = (from - self.ear) / splat(distance);
        const here = self.world.hit(self.ear, way, distance);
        const there = self.world.hit(from, -way, distance);
        const outside = (if (here) |hit| hit.distance else 0) + (if (there) |hit| hit.distance else 0);
        const thick = math.clamp(distance - outside, 0.01, thickest);
        const heavy = thick * stuffs.weight(if (here) |hit| hit.stuff else .unknown);

        var left = units.airOver(distance);
        for (0..3) |band| {
            const lost = @max(0, 20 * @log10(heavy * units.middles[band]) - 47);
            left[band] *= units.fromDecibels(-lost);
        }
        return .{ .key = Way.behind_walls, .from = from, .left = left };
    }

    /// Past a corner. It is heard from there, and quieter the longer the detour is (Maekawa, by the formula of Kurze and Anderson).
    fn bent(self: *Finder, from: V3, distance: f32, before: Way, count: usize) Way {
        var shortest = std.math.inf(f32);
        var found: V3 = undefined;
        if (before.key == around and self.isCorner(before.from, from)) {
            found = before.from;
            shortest = self.lengthBy(found, from);
        }
        for (0..count) |_| {
            if (self.seen_count == 0) break;
            self.next_corner = (self.next_corner + 1) % (2 * self.seen_count);
            const seen = &self.seen[self.next_corner / 2];
            const part: f32 = if (self.next_corner % 2 == 0) 0.5 else 0.96;
            const corner = self.ear + seen.way * splat(@min(seen.hit.distance * part, farthest_corner));
            if (self.lengthBy(corner, from) >= shortest or !self.world.isFree(corner, from)) continue;
            shortest = self.lengthBy(corner, from);
            found = corner;
        }
        if (shortest == std.math.inf(f32)) return .{};

        const corner = self.pulledTight(found, from);
        const after = math.length(from - corner);
        const whole = math.length(corner - self.ear) + after;
        var left = units.airOver(whole);
        for (&left, units.middles) |*band, pitch| {
            const waves = 2 * @max(0, whole - distance) * pitch / units.speed_of_sound;
            band.* /= @sqrt(3 + 20 * waves);
        }
        return .{ .key = around, .from = corner, .before = after, .left = left };
    }

    fn lengthBy(self: *const Finder, corner: V3, from: V3) f32 {
        return math.length(corner - self.ear) + math.length(from - corner);
    }

    fn isCorner(self: *const Finder, corner: V3, from: V3) bool {
        return self.world.isFree(self.ear, corner) and self.world.isFree(corner, from);
    }

    /// Moves the corner toward the straight line for as long as both ends still see it.
    fn pulledTight(self: *const Finder, corner: V3, from: V3) V3 {
        const along = math.normalize(from - self.ear);
        const aim = self.ear + along * splat(math.dot(corner - self.ear, along));
        var free: f32 = 0;
        var blocked: f32 = 1;
        for (0..6) |_| {
            const middle = (free + blocked) / 2;
            if (self.isCorner(corner + (aim - corner) * splat(middle), from)) free = middle else blocked = middle;
        }
        return corner + (aim - corner) * splat(free);
    }

    /// A flat wall sends a sound back as if there were another one behind it.
    fn addEchoes(self: *const Finder, from: V3, before: *const Ways, ways: *Ways, is_in_hurry: bool) void {
        var found: [most_ways - echoes_from]Way = @splat(.{});
        for (self.walls[0..self.wall_count]) |wall| {
            if (is_in_hurry and !hasEcho(before, wall.key)) continue;
            if (self.echoOf(wall, from, &found)) |way| self.keepLouder(&found, way);
        }

        // Those that were there keep their places, and the others take what is left.
        for (&found) |*way| for (before[echoes_from..], ways[echoes_from..]) |old, *place| {
            if (way.key == 0 or old.key != way.key) continue;
            place.* = way.*;
            way.key = 0;
        };
        for (found) |way| if (way.key != 0) for (ways[echoes_from..]) |*place| {
            if (place.key != 0) continue;
            place.* = way;
            break;
        };
    }

    fn echoOf(self: *const Finder, wall: Wall, from: V3, found: []const Way) ?Way {
        const out = wall.out;
        const behind = math.dot(from - wall.place, out);
        if (behind <= 0.02) return null;
        const image = from - out * splat(2 * behind);
        const far = math.length(image - self.ear);
        const way = (image - self.ear) / splat(far);

        const is_too_far = for (found) |known| {
            if (known.key == 0 or known.length(self.ear) > far) break false;
        } else true;
        if (is_too_far) return null;

        const distance = math.dot(wall.place - self.ear, out) / math.dot(way, out);
        const place = self.ear + way * splat(distance);
        const is_wall_there = @abs(self.world.distance(self.ear, way, distance + 0.1) - distance) < 0.05;
        if (!is_wall_there or !self.world.isFree(place + out * splat(0.01), from)) return null;
        return .{ .key = wall.key, .from = image, .left = @as(V3, units.airOver(far)) * @as(V3, wall.left) };
    }

    fn keepLouder(self: *const Finder, found: []Way, way: Way) void {
        var farthest: usize = 0;
        for (found, 0..) |known, number| {
            if (known.key == 0) {
                found[number] = way;
                return;
            }
            if (known.length(self.ear) > found[farthest].length(self.ear)) farthest = number;
        }
        if (way.length(self.ear) < found[farthest].length(self.ear)) found[farthest] = way;
    }
};

fn hasEcho(ways: *const Ways, key: u32) bool {
    return for (ways[echoes_from..]) |way| {
        if (way.key == key) break true;
    } else false;
}

/// Which way a wall looks, and how far away from the middle of the world it is.
fn keyOf(place: V3, out: V3) u32 {
    const turn: @Vector(3, i32) = @intFromFloat(@round(out * splat(20)));
    const far: i32 = @intFromFloat(@round(math.dot(place, out) * 5));
    const key = std.hash.Murmur2_32.hash(std.mem.asBytes(&[4]i32{ turn[0], turn[1], turn[2], far }));
    return std.math.clamp(key, first_wall, Way.in_head - 1);
}

/// Directions with about the same space between them (a spiral of Fibonacci).
fn evenly(number: usize) V3 {
    const golden = 2.39996323;
    const height = 1 - 2 * (@as(f32, @floatFromInt(number)) + 0.5) / looks;
    const wide = @sqrt(1 - height * height);
    const angle = golden * @as(f32, @floatFromInt(number));
    return .{ wide * @cos(angle), height, wide * @sin(angle) };
}
