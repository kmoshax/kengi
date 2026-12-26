//! Looks at what a map puts somewhere: how crowded each plant grew, and where its leaves are in the way of light.
const std = @import("std");
const plants = @import("plants");
const Crowd = @import("crowd.zig").Crowd;
const layout = plants.layout;

pub const Placing = struct {
    plants: []layout.Placed,
    /// The crowns over each square, as rays.slang reads them, and how many squares there are along each side.
    roofs: []u32,
    side: u32,
    /// Between which heights all crowns are.
    crowns: [2]f32,

    pub fn init(gpa: std.mem.Allocator, placed: []const plants.Placed, kinds: []const layout.Kind) !Placing {
        const known = try gpa.alloc(layout.Placed, placed.len);
        errdefer gpa.free(known);

        var scratch: std.heap.ArenaAllocator = .init(gpa);
        defer scratch.deinit();
        const crowds: []const Crowd = try Crowd.sortAll(scratch.allocator(), placed, kinds);
        for (placed, known) |plant, *one| {
            const neighbours: Neighbours = .around(plant, crowds, kinds);
            one.* = .{
                .foot = plant.foot,
                .size = plant.size,
                .turn = .{ @cos(plant.yaw), -@sin(plant.yaw) },
                .room = neighbours.room,
                .stand = @backingInt(neighbours.stand),
                .kind = plant.kind,
            };
        }

        const side = sideFor(placed, kinds);
        return .{ .plants = known, .side = side, .crowns = heightsOf(placed, kinds), .roofs = try coverAll(gpa, placed, kinds, side) };
    }

    pub fn free(self: Placing, gpa: std.mem.Allocator) void {
        gpa.free(self.plants);
        gpa.free(self.roofs);
    }
};

const Neighbours = struct {
    stand: plants.Stand,
    room: [2]f32,

    const Ways = std.bit_set.IntegerBitSet(16);
    /// Whoever is lower than this share of a plant takes no light from it.
    const as_high = 0.7;
    /// Nor does anybody farther away than this many times what both reach.
    const as_near = 1.3;

    /// Looks into all directions for something that is about as high and stands so near that it takes light away.
    fn around(plant: plants.Placed, crowds: []const Crowd, kinds: []const layout.Kind) Neighbours {
        const height = kinds[plant.kind].height * plant.size;
        const reach = kinds[plant.kind].reach * plant.size;
        var closed: Ways = .empty;
        for (crowds, kinds) |*crowd, kind| {
            if (crowd.height <= height * as_high) continue;

            var near = crowd.near(plant.foot, (reach + crowd.reach) * as_near);
            while (near.next()) |others| for (others) |other| {
                const x = other.foot[0] - plant.foot[0];
                const z = other.foot[2] - plant.foot[2];
                const far = @sqrt(x * x + z * z);
                const other_reach = kind.reach * other.size;
                const is_near = far > 0.01 and far < (reach + other_reach) * as_near;
                if (is_near and kind.height * other.size > height * as_high) close(&closed, std.math.atan2(z, x), std.math.atan2(other_reach * 0.8, far));
            };
        }
        return .of(closed);
    }

    fn close(closed: *Ways, middle: f32, half: f32) void {
        for (0..Ways.bit_length) |way| {
            const aside = @mod(angleOf(way) - middle + std.math.pi, std.math.tau) - std.math.pi;
            if (@abs(aside) < half) closed.set(way);
        }
    }

    /// In a hedge light comes from two sides, which is as good as standing alone.
    fn of(closed: Ways) Neighbours {
        var room: @Vector(2, f32) = @splat(0);
        for (0..Ways.bit_length) |way| {
            if (!closed.isSet(way)) room += .{ @cos(angleOf(way)), @sin(angleOf(way)) };
        }
        const is_one_sided = closed.count() * 2 >= Ways.bit_length and @reduce(.Add, room * room) > 4;
        const is_closed = closed.count() >= Ways.bit_length - 2;
        return .{ .stand = if (is_one_sided) .edge else if (is_closed) .inside else .alone, .room = room };
    }

    fn angleOf(way: usize) f32 {
        return @as(f32, @floatFromInt(way)) * std.math.tau / Ways.bit_length;
    }
};

fn heightsOf(placed: []const plants.Placed, kinds: []const layout.Kind) [2]f32 {
    var low: f32 = std.math.floatMax(f32);
    var high: f32 = -std.math.floatMax(f32);
    for (placed) |plant| {
        low = @min(low, plant.foot[1]);
        high = @max(high, plant.foot[1] + kinds[plant.kind].height * plant.size);
    }
    return .{ low, high };
}

fn sideFor(placed: []const plants.Placed, kinds: []const layout.Kind) u32 {
    var far: f32 = 0;
    for (placed) |plant| {
        const reach = kinds[plant.kind].reach * plant.size;
        far = @max(far, @abs(plant.foot[0]) + reach, @abs(plant.foot[2]) + reach);
    }
    const half: u32 = @intFromFloat(@ceil(far / layout.fine_roof));
    return @min(half * 2, plants.most_squares);
}

/// All that grows over one square.
const Roof = struct {
    low: f32 = std.math.floatMax(f32),
    high: f32 = -std.math.floatMax(f32),
    /// How much light one square metre of leaves would take away, summed up over all of them.
    leaves: f32 = 0,
    most: f32 = 0,
    kind: u32 = 0,

    /// A crown is round: `round` is how high it is there, compared with its middle.
    fn add(self: *Roof, plant: plants.Placed, kind: layout.Kind, share: f32, round: f32) void {
        const middle = plant.foot[1] + (kind.leaves_from + kind.height) / 2 * plant.size;
        const half = (kind.height - kind.leaves_from) / 2 * plant.size;
        const reach = kind.reach * plant.size;
        const ball = 4.0 / 3.0 * std.math.pi * reach * reach * half;
        const leaves = kind.dense / plant.size * ball * share;
        self.low = @min(self.low, middle - half * round);
        self.high = @max(self.high, middle + half * round);
        self.leaves += leaves;
        if (leaves > self.most) {
            self.most = leaves;
            self.kind = plant.kind;
        }
    }

    fn pack(self: Roof) u32 {
        if (self.leaves == 0) return 0;
        const high = @max(self.high - self.low, 0.1);
        return plants.packedRoof(self.low, high, self.leaves / (high * layout.fine_roof * layout.fine_roof), self.kind);
    }
};

/// Each crown lies over the squares below it, and most over the one below its middle.
fn coverAll(gpa: std.mem.Allocator, placed: []const plants.Placed, kinds: []const layout.Kind, side: u32) ![]u32 {
    const roofs = try gpa.alloc(Roof, @as(usize, side) * side);
    defer gpa.free(roofs);
    @memset(roofs, .{});

    for (placed) |plant| {
        const kind = kinds[plant.kind];
        const reach = kind.reach * plant.size * 0.8;
        // Its leaves are shared out by points that are spread evenly over a disc.
        const points = 32;
        for (0..points) |number| {
            const share = (@as(f32, @floatFromInt(number)) + 0.5) / points;
            const angle = @as(f32, @floatFromInt(number)) * std.math.pi * (3.0 - @sqrt(5.0));
            const x = squareOf(plant.foot[0] + @cos(angle) * @sqrt(share) * reach, side) orelse continue;
            const z = squareOf(plant.foot[2] + @sin(angle) * @sqrt(share) * reach, side) orelse continue;
            const round = @sqrt(1 - share);
            const usual = 2.0 / 3.0;
            roofs[z * side + x].add(plant, kind, round / usual / points, round);
        }
    }

    const all = try gpa.alloc(u32, roofs.len);
    for (roofs, all) |roof, *one| one.* = roof.pack();
    return all;
}

fn squareOf(place: f32, side: u32) ?usize {
    const number = @floor(place / layout.fine_roof) + @as(f32, @floatFromInt(side / 2));
    return if (number >= 0 and number < @as(f32, @floatFromInt(side))) @intFromFloat(number) else null;
}
