//! All plants of one kind, sorted into squares of the ground, so that whoever looks for those near a place does not look at all of them.
const std = @import("std");
const plants = @import("plants");
const layout = plants.layout;

/// In metres.
const square = 4;

pub const Crowd = struct {
    /// Row after row of squares, which begin at `corner`.
    members: []plants.Placed = &.{},
    /// Where the plants of each square begin in `members`, and at last where they end.
    starts: []u32 = &.{},
    corner: @Vector(2, f32) = @splat(0),
    across: @Vector(2, i32) = @splat(0),
    /// Of the largest one.
    height: f32 = 0,
    reach: f32 = 0,

    /// One for each kind. Everything in it lives in `arena`.
    pub fn sortAll(arena: std.mem.Allocator, placed: []const plants.Placed, kinds: []const layout.Kind) ![]Crowd {
        const lists = try arena.alloc(std.ArrayList(plants.Placed), kinds.len);
        @memset(lists, .empty);
        for (placed) |plant| try lists[plant.kind].append(arena, plant);

        const crowds = try arena.alloc(Crowd, kinds.len);
        for (crowds, lists, kinds) |*crowd, list, kind| crowd.* = try .sort(arena, list.items, kind);
        return crowds;
    }

    fn sort(arena: std.mem.Allocator, placed: []const plants.Placed, kind: layout.Kind) !Crowd {
        if (placed.len == 0) return .{};

        var low = groundOf(placed[0]);
        var high = low;
        var size: f32 = 0;
        for (placed) |plant| {
            low = @min(low, groundOf(plant));
            high = @max(high, groundOf(plant));
            size = @max(size, plant.size);
        }

        var self: Crowd = .{ .corner = low, .height = kind.height * size, .reach = kind.reach * size };
        self.across = self.squareAt(high) + @as(@Vector(2, i32), @splat(1));
        self.members = try arena.alloc(plants.Placed, placed.len);
        self.starts = try arena.alloc(u32, @intCast(@reduce(.Mul, self.across) + 1));

        // First how many are in each square, then where the last one of it lies, and every plant moves that one forward.
        @memset(self.starts, 0);
        for (placed) |plant| self.starts[self.numberOf(self.squareAt(groundOf(plant)))] += 1;
        var sum: u32 = 0;
        for (self.starts) |*start| {
            sum += start.*;
            start.* = sum;
        }
        for (placed) |plant| {
            const start = &self.starts[self.numberOf(self.squareAt(groundOf(plant)))];
            start.* -= 1;
            self.members[start.*] = plant;
        }
        return self;
    }

    /// Everyone whose foot is not farther away than `radius`, and some that are.
    pub fn near(self: *const Crowd, foot: [3]f32, radius: f32) Near {
        const middle: @Vector(2, f32) = .{ foot[0], foot[2] };
        const last = self.across - @as(@Vector(2, i32), @splat(1));
        const from = @max(self.squareAt(middle - @as(@Vector(2, f32), @splat(radius))), @as(@Vector(2, i32), @splat(0)));
        const to = @min(self.squareAt(middle + @as(@Vector(2, f32), @splat(radius))), last);
        return .{ .crowd = self, .from = from, .to = to, .row = from[1] };
    }

    pub const Near = struct {
        crowd: *const Crowd,
        from: @Vector(2, i32),
        to: @Vector(2, i32),
        row: i32,

        /// Those in the next row of squares.
        pub fn next(self: *Near) ?[]const plants.Placed {
            if (self.row > self.to[1] or self.from[0] > self.to[0]) return null;
            const starts = self.crowd.starts;
            const first = starts[self.crowd.numberOf(.{ self.from[0], self.row })];
            const end = starts[self.crowd.numberOf(.{ self.to[0], self.row }) + 1];
            self.row += 1;
            return self.crowd.members[first..end];
        }
    };

    fn squareAt(self: *const Crowd, ground: @Vector(2, f32)) @Vector(2, i32) {
        return @intFromFloat(@floor((ground - self.corner) / @as(@Vector(2, f32), @splat(square))));
    }

    fn numberOf(self: *const Crowd, place: @Vector(2, i32)) usize {
        return @intCast(place[1] * self.across[0] + place[0]);
    }
};

fn groundOf(plant: plants.Placed) @Vector(2, f32) {
    return .{ plant.foot[0], plant.foot[2] };
}
