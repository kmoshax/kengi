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
    fillColumn: *const fn (x: f64, z: f64, blocks: []u8) void,
};

/// `changes` are the first ones of the ledger, as many as this part shall have.
pub fn make(part: *piece.Part, plan: Plan, key: Key, changes: []const Change, gpa: std.mem.Allocator) void {
    var changed = piece.Changed.find(gpa, key, changes) catch @panic("there is no memory left");
    const area = @as(u64, 1) << @intCast(2 * key.level);
    const corner_x, const corner_z = key.corner();
    var packer: piece.Packer = .init(part);
    var room: [piece.highest]u8 = undefined;
    const blocks = room[0..plan.height];

    for (0..piece.with_edge) |z| for (0..piece.with_edge) |x| {
        @memset(blocks, 0);
        plan.fillColumn(middleOf(corner_x, x, key), middleOf(corner_z, z, key), blocks);
        if (key.level > 0) dropWater(plan.kinds, blocks);
        if (key.level >= first_full_level) fillHoles(blocks);
        changed.put(x + piece.with_edge * z, area, blocks);
        packer.add(blocks);
    };
}

/// The real column that column `number` stands for, where the first one lies outside of the part.
fn middleOf(corner: i32, number: usize, key: Key) f64 {
    const first = corner + (@as(i32, @intCast(number)) - 1) * key.scale();
    return @as(f64, @floatFromInt(first + @divTrunc(key.scale(), 2))) + 0.5;
}

/// Far away there is only the sea, which is no part of the land.
fn dropWater(kinds: []const piece.Kind, blocks: []u8) void {
    for (blocks) |*block| if (!kinds[block.*].solid()) {
        block.* = 0;
    };
}

/// Caves close, and trees stand as thick as their crowns.
fn fillHoles(blocks: []u8) void {
    var above: u8 = 0;
    var y = blocks.len;
    while (y > 0) {
        y -= 1;
        if (blocks[y] == 0) blocks[y] = above else above = blocks[y];
    }
}

/// The same for every program that would make the same world, as far as a few columns can tell.
pub fn hashOf(plan: Plan) u64 {
    var hash: std.hash.Wyhash = .init(plan.height);
    hash.update(std.mem.sliceAsBytes(plan.kinds));

    const across = 8;
    const metres_between = 37;
    for (0..across) |z| for (0..across) |x| {
        var room: [piece.highest]u8 = @splat(0);
        const blocks = room[0..plan.height];
        plan.fillColumn(@as(f64, @floatFromInt(x * metres_between)) - 148.5, @as(f64, @floatFromInt(z * metres_between)) - 148.5, blocks);
        hash.update(blocks);
    };
    return hash.final();
}
