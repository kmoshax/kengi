//! Hills to walk on. A game says how high the ground is at every fourth metre, and between those points it is smooth.
//! The middle is at x 0 and z 0.
const std = @import("std");
const math = @import("math");
const physics = @import("physics");
const shaders = @import("shaders");
const V3 = math.V3;
const splat = math.splat;

pub const layout = @import("layout.zig");

/// Metres from one point to the next.
pub const apart = shaders.heights_apart;
/// Points along each side of the largest world, which is 8 km wide.
pub const most_points = 2048;

/// Where somebody bumps into the ground it is made of triangles this wide, as it is drawn near the eye.
const cell = 1;
/// How deep the ground is, for whoever got into it.
const depth = 20;
/// Nobody comes nearer to the edge than this.
const edge = 16;

/// What a game says about its hills, in the memory that it shares with the engine.
pub const Share = extern struct {
    /// Points along each side. Zero when there are no hills.
    side: u32,
    /// Goes up when they were made again.
    version: u32,
    soils: [layout.most_soils]shaders.Material,
    heights: [most_points * most_points]f32,
    /// As in `Hills.covers`.
    covers: [most_points * most_points]u32,

    /// Hills stay from one picture to the next.
    pub fn clear(_: *Share) void {}

    /// What the same game would only make again.
    pub fn lasting(self: *Share) [3][]u8 {
        const count = @as(usize, self.side) * self.side;
        const before_heights = std.mem.asBytes(self)[0..@offsetOf(Share, "heights")];
        return .{ before_heights, std.mem.sliceAsBytes(self.heights[0..count]), std.mem.sliceAsBytes(self.covers[0..count]) };
    }

    pub fn walls(self: *const Share, _: [*]u8) Hills {
        return .{ .side = @intCast(self.side), .heights = &self.heights };
    }
};

pub const Hills = struct {
    side: i32 = 0,
    heights: [*]const f32 = undefined,

    fn at(self: Hills, x: i32, z: i32) f32 {
        const last = self.side - 1;
        return self.heights[@intCast(std.math.clamp(z, 0, last) * self.side + std.math.clamp(x, 0, last))];
    }

    /// How high the ground is there. Smooth through all points, the way of Catmull and Rom. shaders/heights.slang does the same.
    pub fn height(self: Hills, x: f32, z: f32) f32 {
        const middle: f32 = @floatFromInt(@divExact(self.side, 2));
        const across = x / apart + middle;
        const along = z / apart + middle;
        const left: i32 = @intFromFloat(@floor(across));
        const front: i32 = @intFromFloat(@floor(along));
        const from_left = shares(across - @floor(across));
        const from_front = shares(along - @floor(along));

        var sum: f32 = 0;
        inline for (0..4) |row| {
            const z_point = front - 1 + @as(i32, @intCast(row));
            const points: @Vector(4, f32) = .{ self.at(left - 1, z_point), self.at(left, z_point), self.at(left + 1, z_point), self.at(left + 2, z_point) };
            sum += from_front[row] * @reduce(.Add, points * from_left);
        }
        return sum;
    }

    fn reachFromMiddle(self: Hills) f32 {
        return @as(f32, @floatFromInt(self.side)) * apart / 2 - edge;
    }

    pub fn near(self: Hills, low: V3, high: V3, found: *physics.Near) void {
        if (self.side == 0) return;
        self.addEdge(low, high, found);

        // Something large bumps into larger triangles, so that there are never too many.
        const most_cells = 6;
        const width = @max(high[0] - low[0], high[2] - low[2]);
        const size = cell * @ceil(@max(1, width / (most_cells - 1)));
        const first_x = @floor(low[0] / size);
        const first_z = @floor(low[2] / size);
        const count_x: usize = @intFromFloat(@floor(high[0] / size) - first_x + 1);
        const count_z: usize = @intFromFloat(@floor(high[2] / size) - first_z + 1);

        for (0..count_z) |z| for (0..count_x) |x| {
            const corner: Corner = .{ .x = (first_x + @as(f32, @floatFromInt(x))) * size, .z = (first_z + @as(f32, @floatFromInt(z))) * size, .size = size };
            for (self.trianglesAt(corner)) |triangle| triangle.addTo(low, high, found);
        };
    }

    /// Nobody walks out of the world.
    fn addEdge(self: Hills, low: V3, high: V3, found: *physics.Near) void {
        const reach = self.reachFromMiddle();
        const wide = 100;
        inline for (.{ 0, 2 }) |axis| {
            const side: f32 = if (high[axis] > reach) 1 else if (low[axis] < -reach) -1 else 0;
            if (side != 0) {
                var center = (low + high) * splat(0.5);
                center[axis] = side * (reach + wide / 2);
                var size = high - low + splat(wide);
                size[axis] = wide;
                found.addBox(.{ .center = center, .size = size });
            }
        }
    }

    pub fn distance(self: Hills, from: V3, direction: V3, reach: f32) ?f32 {
        if (self.side == 0) return null;
        if (from[1] < self.height(from[0], from[2])) return 0;

        var squares: math.Squares = .along(from, direction, 0, reach, apart);
        while (squares.next()) |square| {
            const lowest = from[1] + direction[1] * (if (direction[1] < 0) square.leaves else square.enters);
            if (lowest > self.highestIn(square.x, square.z)) continue;
            if (self.distanceIn(from, direction, square)) |far| return far;
        }
        return null;
    }

    /// No ground between these four points is higher.
    fn highestIn(self: Hills, x: i32, z: i32) f32 {
        const left = x + @divExact(self.side, 2);
        const front = z + @divExact(self.side, 2);
        var lowest = std.math.inf(f32);
        var highest = -std.math.inf(f32);
        var row = front - 1;
        while (row <= front + 2) : (row += 1) {
            var column = left - 1;
            while (column <= left + 2) : (column += 1) {
                lowest = @min(lowest, self.at(column, row));
                highest = @max(highest, self.at(column, row));
            }
        }
        // Between its points a smooth curve goes a little further than they do.
        return highest + (highest - lowest) * 0.3;
    }

    fn distanceIn(self: Hills, from: V3, direction: V3, square: math.Square) ?f32 {
        var cells: math.Squares = .along(from, direction, square.enters, square.leaves, cell);
        while (cells.next()) |inside| {
            const corner: Corner = .{ .x = @floatFromInt(inside.x * cell), .z = @floatFromInt(inside.z * cell), .size = cell };
            for (self.trianglesAt(corner)) |triangle| {
                const far = triangle.distance(from, direction) orelse continue;
                const slack = 1e-3;
                if (far >= inside.enters - slack and far <= inside.leaves + slack) return @max(0, far);
            }
        }
        return null;
    }

    const Corner = struct { x: f32, z: f32, size: f32 };

    fn trianglesAt(self: Hills, corner: Corner) [2]Triangle {
        const right = corner.x + corner.size;
        const back = corner.z + corner.size;
        const first: V3 = .{ corner.x, self.height(corner.x, corner.z), corner.z };
        const last: V3 = .{ right, self.height(right, back), back };
        return .{
            .{ .first = first, .aside = .{ right, self.height(right, corner.z), corner.z }, .last = last },
            .{ .first = first, .aside = .{ corner.x, self.height(corner.x, back), back }, .last = last },
        };
    }
};

/// How much each of four points in a row counts, `part` of the way from the second to the third.
fn shares(part: f32) @Vector(4, f32) {
    const square = part * part;
    const cube = square * part;
    return .{
        0.5 * (-part + 2 * square - cube),
        0.5 * (2 - 5 * square + 3 * cube),
        0.5 * (part + 4 * square - 3 * cube),
        0.5 * (-square + cube),
    };
}

/// Half a square of ground. Its longest side goes from `first` to `last`.
const Triangle = struct {
    first: V3,
    aside: V3,
    last: V3,

    /// Straight up from the ground, as far as it goes to a side for one metre up.
    fn upward(self: Triangle) V3 {
        const normal = math.cross(self.aside - self.first, self.last - self.first);
        return normal / splat(normal[1]);
    }

    fn addTo(self: Triangle, low: V3, high: V3, found: *physics.Near) void {
        const top = @max(self.first, @max(self.aside, self.last));
        var bottom = @min(self.first, @min(self.aside, self.last));
        bottom[1] -= depth;
        if (@reduce(.Or, bottom > high) or @reduce(.Or, top < low)) return;

        const middle = (self.first + self.last) * splat(0.5);
        const outward = middle - self.aside;
        const across: V3 = .{ std.math.sign(outward[0]), 0, std.math.sign(outward[2]) };
        found.addMadeShape(bottom, top, &.{
            through(self.first, math.normalize(self.upward())),
            through(bottom, .{ 0, -1, 0 }),
            through(middle, across * splat(std.math.sqrt1_2)),
            through(self.aside, .{ -across[0], 0, 0 }),
            through(self.aside, .{ 0, 0, -across[2] }),
        });
    }

    fn through(point: V3, normal: V3) physics.Plane {
        return .{ .normal = normal, .far = math.dot(normal, point) };
    }

    fn distance(self: Triangle, from: V3, direction: V3) ?f32 {
        const normal = self.upward();
        const speed = math.dot(normal, direction);
        const above = math.dot(normal, from - self.first);
        if (speed > -1e-7) return null;

        const far = above / -speed;
        const from_first = from + direction * splat(far) - self.first;
        const is_right_half = from_first[0] >= from_first[2];
        const wants_right_half = self.aside[0] > self.first[0];
        return if (is_right_half == wants_right_half) far else null;
    }
};
