//! Asks the game what its columns hold, and makes parts of the land out of that.
const std = @import("std");
const piece = @import("blocks");
const Change = @import("engine").Change;
const Key = piece.Key;

/// From this level on, columns are too coarse to look under a roof or a crown.
const first_full_level = 2;

/// What the game said about its world.
pub const Plan = struct {
    height: usize,
    kinds: []const piece.Kind,
    /// Gives the height from which on nothing was filled.
    fillColumn: *const fn (x: f64, z: f64, blocks: []u8) usize,
};

/// `changes` are the first ones of the ledger, as many as this part shall have.
pub fn make(part: *piece.Part, plan: Plan, key: Key, changes: []const Change, gpa: std.mem.Allocator) void {
    var changed = piece.Changed.find(gpa, key, changes) catch @panic("there is no memory left");
    const corner_x, const corner_z = key.corner();
    var packer: piece.Packer = .init(part);

    for (0..piece.with_edge) |number_z| for (0..piece.with_edge) |number_x| {
        const x = corner_x + (@as(i32, @intCast(number_x)) - 1) * key.scale();
        const z = corner_z + (@as(i32, @intCast(number_z)) - 1) * key.scale();
        const number = number_x + piece.with_edge * number_z;

        if (key.level == 0) {
            var column: Column = undefined;
            column.make(plan, x, z);
            column.change(&changed, number, 1);
            packer.add(column.filled(), @splat(0));
        } else {
            var far: FarColumn = undefined;
            far.look(plan, x, z, key);
            far.change(&changed, number, key);
            packer.add(far.chosen.filled(), far.tops);
        }
    };
}

/// All blocks above one place.
const Column = struct {
    room: [piece.highest]u8,
    height: usize,
    /// From here on there is only air.
    top: usize,

    fn make(self: *Column, plan: Plan, x: i32, z: i32) void {
        self.height = plan.height;
        const blocks = self.room[0..self.height];
        @memset(blocks, 0);
        self.top = plan.fillColumn(@as(f64, @floatFromInt(x)) + 0.5, @as(f64, @floatFromInt(z)) + 0.5, blocks);
        self.lowerTop();
    }

    fn lowerTop(self: *Column) void {
        while (self.top > 0 and self.room[self.top - 1] == 0) self.top -= 1;
    }

    fn filled(self: *const Column) []const u8 {
        return self.room[0..self.top];
    }

    fn topKind(self: *const Column) u8 {
        return if (self.top == 0) 0 else self.room[self.top - 1];
    }

    /// `area` is how many real columns it stands for.
    fn change(self: *Column, changed: *piece.Changed, number: usize, area: u64) void {
        self.top = @max(self.top, changed.put(number, area, self.room[0..self.height]));
        self.lowerTop();
    }

    /// Far away there is only the sea, which is no part of the land. Caves close, and trees stand as thick as their crowns.
    fn simplify(self: *Column, kinds: []const piece.Kind, closes_holes: bool) void {
        var above: u8 = 0;
        var y = self.top;
        while (y > 0) {
            y -= 1;
            const block = &self.room[y];
            if (!kinds[block.*].solid()) block.* = 0;
            if (closes_holes and block.* == 0) block.* = above;
            above = block.*;
        }
        self.lowerTop();
    }
};

/// A wide column that stands for all real ones in it. It looks at four of them, so that neither a river nor a single tree is
/// everything or nothing. Their colours are mixed as in Aokana (Fang and others, 2025).
const FarColumn = struct {
    columns: [4]Column,
    /// The one whose height at least half of them reach.
    chosen: *Column,
    tops: piece.Tops,

    /// x and z are its lowest corner.
    fn look(self: *FarColumn, plan: Plan, x: i32, z: i32, key: Key) void {
        const near = @divTrunc(key.scale(), 4);
        const far = key.scale() - 1 - near;
        const places = [4][2]i32{ .{ near, near }, .{ far, near }, .{ near, far }, .{ far, far } };

        var heights: [4]usize = undefined;
        for (places, &self.columns, &heights) |place, *column, *height| {
            column.make(plan, x + place[0], z + place[1]);
            column.simplify(plan.kinds, key.level >= first_full_level);
            height.* = column.top;
        }
        self.chosen = &self.columns[secondHighest(heights)];

        // What lies much lower is hidden beside something high: the ground under a tree does not show in its crown.
        const lowest = self.chosen.top -| @as(usize, @intCast(key.scale()));
        for (&self.columns, &self.tops) |*column, *top| top.* = if (column.top < lowest) self.chosen.topKind() else column.topKind();
    }

    /// Who changes the top changes what is seen from above.
    fn change(self: *FarColumn, changed: *piece.Changed, number: usize, key: Key) void {
        const top = self.chosen.top;
        const kind = self.chosen.topKind();
        self.chosen.change(changed, number, @as(u64, 1) << @intCast(2 * key.level));
        const is_the_same = self.chosen.top == top and self.chosen.topKind() == kind;
        if (!is_the_same) self.tops = @splat(self.chosen.topKind());
    }
};

fn secondHighest(heights: [4]usize) usize {
    const highest = std.mem.findMax(usize, &heights);
    var best = (highest + 1) % 4;
    for (heights, 0..) |height, i| {
        if (i != highest and height > heights[best]) best = i;
    }
    return best;
}

/// The same for every program that would make the same world, as far as a few columns can tell.
pub fn hashOf(plan: Plan) u64 {
    var hash: std.hash.Wyhash = .init(plan.height);
    hash.update(std.mem.sliceAsBytes(plan.kinds));

    const across = 8;
    const metres_between = 37;
    for (0..across) |z| for (0..across) |x| {
        var column: Column = undefined;
        column.make(plan, @as(i32, @intCast(x * metres_between)) - 149, @as(i32, @intCast(z * metres_between)) - 149);
        hash.update(column.filled());
    };
    return hash.final();
}
