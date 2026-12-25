//! Lets a plant grow from its description: stems and branches out of each other, and leaves on the last ones (after Jason Weber and Joseph Penn,
//! "Creation and Rendering of Realistic Trees", 1995).
const std = @import("std");
const math = @import("math");
const plants = @import("plants.zig");
const layout = @import("layout.zig");
const V3 = math.V3;
const splat = math.splat;
const rotation = math.rotation;

const Branch = plants.Branch;
const Plant = plants.Plant;
const up: V3 = .{ 0, 1, 0 };

/// Leaves and shoots go around their stem in steps of this angle, so that few stand above each other.
const golden = 2.39996;

/// One plant as it stands, with its root at the origin.
pub const Grown = struct {
    /// The thickest first.
    sticks: []layout.Stick,
    /// In no order, so that any first part of them has the shape of the whole.
    sprays: []layout.Spray,
    height: f32,
    /// How far it reaches from its middle, and how high up its leaves begin.
    reach: f32,
    leaves_from: f32,

    pub fn free(self: Grown, gpa: std.mem.Allocator) void {
        gpa.free(self.sticks);
        gpa.free(self.sprays);
    }
};

pub fn grow(gpa: std.mem.Allocator, plant: *const Plant, seed: u64) !Grown {
    var random: std.Random.DefaultPrng = .init(seed);
    var growing: Growing = .{ .gpa = gpa, .plant = plant, .random = random.random() };
    defer growing.nodes.deinit(gpa);
    defer growing.leaves.deinit(gpa);

    try growing.growStems();
    return growing.finish();
}

/// A place along a stem.
const Node = struct {
    at: V3,
    /// Where the stem goes from here.
    way: V3,
    /// The one before it. A stem out of the ground has none.
    before: ?u32,
    /// How many ends all that grows from here has, which is how much water comes through.
    ends: f32 = 0,
};

/// Part of a stem: its nodes, from the root to the end.
const Stem = struct {
    first: u32,
    count: u32,
    length: f32,

    /// The node before a place, which is given from 0 to 1, and how far it is from there to the next.
    fn find(self: Stem, along: f32) struct { u32, f32 } {
        const place = std.math.clamp(along, 0, 0.9999) * @as(f32, @floatFromInt(self.count - 1));
        return .{ self.first + @as(u32, @intFromFloat(place)), place - @floor(place) };
    }
};

const Growing = struct {
    gpa: std.mem.Allocator,
    plant: *const Plant,
    random: std.Random,
    nodes: std.ArrayList(Node) = .empty,
    leaves: std.ArrayList(LeafPlace) = .empty,

    const LeafPlace = struct { at: V3, way: V3 };

    fn growStems(self: *Growing) !void {
        const plant = self.plant;
        for (0..plant.stems) |number| {
            const angle = @as(f32, @floatFromInt(number)) * golden + self.between(0, 0.8);
            const lean = plant.lean * if (plant.stems > 1) self.between(0.2, 1) else 1;
            const aside: V3 = .{ @cos(angle), 0, @sin(angle) };
            const way = math.normalize(up * splat(@cos(lean)) + aside * splat(@sin(lean)));
            const from = if (plant.stems > 1) aside * splat(plant.girth * self.between(0.3, 1.6)) else splat(0);
            const length = plant.height * plant.stem_part * if (plant.stems > 1) self.between(0.7, 1) else 1;
            try self.growOut(0, null, from, way, length, plant.droop, plant.wander);
        }
    }

    /// One stem, and everything on it.
    fn growOut(self: *Growing, level: usize, before: ?u32, from: V3, way: V3, length: f32, droop: f32, wander: f32) error{OutOfMemory}!void {
        const stem = try self.addStem(before, from, way, length, droop, wander);
        if (level == self.plant.branch_count) return self.addLeaves(stem);

        const branch = &self.plant.branches[level];
        const wanted = branch.count * if (level == 0) 1 else std.math.clamp(length / self.usualLength(level), 0.3, 1.3);
        const count: usize = @intFromFloat(@max(1, @round(wanted * self.between(0.9, 1.1))));
        const turn = self.between(0, std.math.tau);
        for (0..count) |number| {
            const share = (@as(f32, @floatFromInt(number)) + self.between(0.1, 0.9)) / @as(f32, @floatFromInt(count));
            const node, const part = stem.find(branch.from + (1 - branch.from) * share);
            const start = self.nodes.items[node];
            const next = self.nodes.items[node + 1];

            const angle = branch.angle + (branch.top_angle - branch.angle) * share + self.between(-0.12, 0.12);
            const around = if (branch.in_rows != 0) self.rowAngle(number) else turn + @as(f32, @floatFromInt(number)) * golden + self.between(-0.4, 0.4);
            const outward = turnedAway(start.way, angle, around);
            const longest = if (level == 0) self.plant.height * self.plant.crown.width(share) else stem.length * (1.15 - 0.65 * share);
            try self.growOut(
                level + 1,
                node,
                start.at + (next.at - start.at) * splat(part),
                outward,
                longest * branch.length * self.between(0.75, 1.15),
                branch.droop,
                branch.wander,
            );
        }
        // The end of a stem carries on as the thinnest of its branches.
        const last = stem.first + stem.count - 1;
        const end = self.nodes.items[last];
        const longest = if (level == 0) self.plant.height * self.plant.crown.width(1) else stem.length * 0.5;
        try self.growOut(level + 1, last, end.at, end.way, @max(longest * branch.length, 0.05), branch.droop, branch.wander);
    }

    fn usualLength(self: *const Growing, level: usize) f32 {
        var length = self.plant.height * 0.8;
        for (self.plant.branches[0..level]) |branch| length *= branch.length;
        return length;
    }

    /// To the left and to the right, one after the other.
    fn rowAngle(self: *Growing, number: usize) f32 {
        const side: f32 = if (number % 2 == 0) 0 else std.math.pi;
        return side + self.between(-0.25, 0.25);
    }

    fn addStem(self: *Growing, before: ?u32, from: V3, direction: V3, length: f32, droop: f32, wander: f32) !Stem {
        const count: u32 = @intFromFloat(std.math.clamp(@ceil(length / (self.plant.height * 0.045)) + 2, 3, 20));
        const step = length / @as(f32, @floatFromInt(count - 1));
        const share = 1 / @as(f32, @floatFromInt(count - 1));

        const first: u32 = @intCast(self.nodes.items.len);
        var at = from;
        var way = direction;
        for (0..count) |number| {
            try self.nodes.append(self.gpa, .{ .at = at, .way = way, .before = if (number == 0) before else first + @as(u32, @intCast(number)) - 1 });
            const lies = @sqrt(@max(0, 1 - way[1] * way[1]));
            const pull = up * splat(-droop * share * (0.35 + 0.65 * lies));
            way = math.normalize(way + pull + self.anyWay() * splat(wander * @sqrt(share)));
            at += way * splat(step);
        }
        return .{ .first = first, .count = count, .length = length };
    }

    fn addLeaves(self: *Growing, stem: Stem) !void {
        const leaf = &self.plant.leaf;
        const count: usize = @intFromFloat(@max(1, @round(stem.length * leaf.on_metre)));
        const turn = self.between(0, std.math.tau);
        for (0..count + 1) |number| {
            const is_last = number == count;
            const share = (@as(f32, @floatFromInt(number)) + 0.5) / @as(f32, @floatFromInt(count));
            const node, const part = stem.find(if (is_last) 1 else leaf.from + (1 - leaf.from) * share);
            const start = self.nodes.items[node];
            const next = self.nodes.items[node + 1];

            const around = if (leaf.in_rows != 0) self.rowAngle(number) else turn + @as(f32, @floatFromInt(number)) * golden;
            const outward = if (is_last) start.way else turnedAway(start.way, leaf.angle + self.between(-0.2, 0.2), around);
            const way = math.normalize(outward - up * splat(leaf.droop * self.between(0.5, 1.5)));
            try self.leaves.append(self.gpa, .{ .at = start.at + (next.at - start.at) * splat(part), .way = way });
        }
        self.nodes.items[stem.first + stem.count - 1].ends = 1;
    }

    /// Away from a stem by `angle`. With `around` 0 it is to the side, so that rows lie flat.
    fn turnedAway(stem: V3, angle: f32, around: f32) V3 {
        const is_upright = @abs(stem[1]) > 0.98;
        const side = math.normalize(math.cross(stem, if (is_upright) .{ 1, 0, 0 } else up));
        const above = math.cross(side, stem);
        const outward = side * splat(@cos(around)) + above * splat(@sin(around));
        return math.normalize(stem * splat(@cos(angle)) + outward * splat(@sin(angle)));
    }

    fn between(self: *Growing, low: f32, high: f32) f32 {
        return low + (high - low) * self.random.float(f32);
    }

    fn anyWay(self: *Growing) V3 {
        return .{ self.between(-1, 1), self.between(-1, 1), self.between(-1, 1) };
    }

    fn finish(self: *Growing) !Grown {
        // Whatever grows out of a node comes later in the list.
        const nodes = self.nodes.items;
        var number = nodes.len;
        while (number > 0) {
            number -= 1;
            if (nodes[number].before) |before| nodes[before].ends += nodes[number].ends;
        }
        const sprays = try self.finishLeaves();
        errdefer self.gpa.free(sprays);

        var grown: Grown = .{ .sticks = try self.finishSticks(), .sprays = sprays, .height = 0, .reach = 0, .leaves_from = std.math.inf(f32) };
        for (self.leaves.items) |leaf| {
            grown.height = @max(grown.height, leaf.at[1]);
            grown.reach = @max(grown.reach, @sqrt(leaf.at[0] * leaf.at[0] + leaf.at[2] * leaf.at[2]));
            grown.leaves_from = @min(grown.leaves_from, leaf.at[1]);
        }
        return grown;
    }

    fn finishSticks(self: *Growing) ![]layout.Stick {
        var sticks: std.ArrayList(layout.Stick) = .empty;
        errdefer sticks.deinit(self.gpa);

        const nodes = self.nodes.items;
        var most_ends: f32 = 1;
        for (nodes) |node| if (node.before == null) {
            most_ends = @max(most_ends, node.ends);
        };
        // Where a stem parts, its branches together are about as thick as it was.
        const thinnest = self.plant.leaf.length * 0.02 + 0.0008;
        const thickest = @max(self.plant.girth / 2, thinnest * 1.01);
        const power = @log(thickest / thinnest) / @max(@log(most_ends), 1e-3);

        for (nodes) |node| {
            const from = nodes[node.before orelse continue];
            try sticks.append(self.gpa, .{
                .from = from.at,
                .to = node.at,
                // A branch begins thinner than the stem that it grows out of.
                .from_radius = thinnest * std.math.pow(f32, @max(1, @min(from.ends, node.ends * 1.3)), power),
                .to_radius = thinnest * std.math.pow(f32, @max(1, node.ends), power),
                .from_way = packedWay(from.way),
                .to_way = packedWay(node.way),
            });
        }
        const list = try sticks.toOwnedSlice(self.gpa);
        std.mem.sort(layout.Stick, list, {}, isThicker);
        return list;
    }

    fn isThicker(_: void, a: layout.Stick, b: layout.Stick) bool {
        return a.from_radius > b.from_radius;
    }

    fn finishLeaves(self: *Growing) ![]layout.Spray {
        self.random.shuffle(LeafPlace, self.leaves.items);
        const open = try Openness.init(self.gpa, self.leaves.items);
        defer open.free(self.gpa);

        const list = try self.gpa.alloc(layout.Spray, self.leaves.items.len);
        for (list, self.leaves.items) |*spray, place| spray.* = .{
            .at = place.at,
            .way = packedWay(place.way),
            .open = open.at(place.at),
        };
        return list;
    }
};

/// A direction in two numbers of 16 bits: a sphere folded into a square.
fn packedWay(way: V3) u32 {
    const flat = way / splat(@abs(way[0]) + @abs(way[1]) + @abs(way[2]));
    var x = flat[0];
    var y = flat[2];
    if (flat[1] < 0) {
        x = (1 - @abs(flat[2])) * if (flat[0] < 0) @as(f32, -1) else 1;
        y = (1 - @abs(flat[0])) * if (flat[2] < 0) @as(f32, -1) else 1;
    }
    const wide: u32 = @intFromFloat(@round((x * 0.5 + 0.5) * 65535));
    const high: u32 = @intFromFloat(@round((y * 0.5 + 0.5) * 65535));
    return wide | high << 16;
}

/// How much of the sky a place between the leaves of a plant sees, counted in cubes.
const Openness = struct {
    const across = 20;
    const Cubes = [across][across][across]f32;

    low: V3,
    size: f32,
    open: *Cubes,

    fn init(gpa: std.mem.Allocator, leaves: []const Growing.LeafPlace) !Openness {
        var low = splat(std.math.inf(f32));
        var high = splat(-std.math.inf(f32));
        for (leaves) |leaf| {
            low = @min(low, leaf.at);
            high = @max(high, leaf.at);
        }
        const self: Openness = .{ .low = low, .size = @max(@reduce(.Max, high - low), 0.01) / (across - 1), .open = try gpa.create(Cubes) };

        const dense = try gpa.create(Cubes);
        defer gpa.destroy(dense);
        dense.* = @splat(@splat(@splat(0)));
        for (leaves) |leaf| {
            const cube = self.cubeOf(leaf.at);
            dense[cube[0]][cube[1]][cube[2]] += 1;
        }
        self.look(dense, @floatFromInt(leaves.len));
        return self;
    }

    fn free(self: Openness, gpa: std.mem.Allocator) void {
        gpa.destroy(self.open);
    }

    fn cubeOf(self: Openness, place: V3) @Vector(3, usize) {
        const inside = std.math.clamp((place - self.low) / splat(self.size) + splat(0.5), splat(0), splat(across - 1));
        return @intFromFloat(inside);
    }

    /// From every cube into nine directions, most of them upward.
    fn look(self: Openness, dense: *const Cubes, leaf_count: f32) void {
        const ways = [_][3]i32{ .{ 0, 1, 0 }, .{ 1, 1, 0 }, .{ -1, 1, 0 }, .{ 0, 1, 1 }, .{ 0, 1, -1 }, .{ 1, 0, 0 }, .{ -1, 0, 0 }, .{ 0, 0, 1 }, .{ 0, 0, -1 } };
        const shares = [_]f32{ 0.24, 0.13, 0.13, 0.13, 0.13, 0.06, 0.06, 0.06, 0.06 };
        // Through the middle of a whole crown hardly any light comes.
        const hides = 45 * across / leaf_count;

        for (0..across) |x| for (0..across) |y| for (0..across) |z| {
            var sum: f32 = 0;
            for (ways, shares) |way, share| {
                var passed: f32 = dense[x][y][z] * 0.4;
                var cube = [3]i32{ @intCast(x), @intCast(y), @intCast(z) };
                while (true) {
                    for (&cube, way) |*place, step| place.* += step;
                    if (@min(cube[0], cube[1], cube[2]) < 0 or @max(cube[0], cube[1], cube[2]) >= across) break;
                    passed += dense[@intCast(cube[0])][@intCast(cube[1])][@intCast(cube[2])];
                }
                sum += share * @exp(-passed * hides);
            }
            self.open[x][y][z] = sum;
        };
    }

    fn at(self: Openness, place: V3) f32 {
        const cube = self.cubeOf(place);
        return self.open[cube[0]][cube[1]][cube[2]];
    }
};
