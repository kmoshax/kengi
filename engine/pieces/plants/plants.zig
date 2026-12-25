//! Grass, herbs, bushes and trees. A game describes them. On its hills it says what grows in every square of 4 metres, and in a map each
//! stands where the map puts it.
const std = @import("std");
const Material = @import("shaders").Material;

pub const layout = @import("layout.zig");
pub const Grown = @import("growth.zig").Grown;
pub const grow = @import("growth.zig").grow;
pub const Stand = @import("crown.zig").Stand;
pub const packedRoof = @import("packing.zig").roof;
pub const leaves_hide = @import("crown.zig").leaves_hide;
pub const sphere = @import("sphere.zig");
pub const Trunks = @import("trunks.zig").Trunks;

/// Along each side of the largest world.
pub const most_squares = 2048;

pub const size_parts = layout.size_parts;
/// Compared with a grown one.
pub const most_size: f32 = 255.0 / @as(f32, size_parts);

pub const Square = extern struct {
    /// What stands there: 0 is nothing, then come the kinds of trees, and from `first_stone` on the rocks.
    tree: u8 = 0,
    /// Compared with a grown one, in parts of `size_parts`.
    size: u8 = 0,
    /// The number of the sward, and how thick it is. Without any thickness nothing grows.
    sward: u8 = 0,
    thick: u8 = 0,
};

/// How something with branches grows, as a book about trees describes it.
pub const Plant = extern struct {
    height: f32,
    /// How thick a stem is at the ground.
    girth: f32,
    /// How many come out of the ground, and how far from upright they grow.
    stems: u32,
    lean: f32,
    /// How much of the height the stem has before it parts into branches for good.
    stem_part: f32,
    /// How far it bends down on its way, or up when it is below 0, and how far to any side.
    droop: f32,
    wander: f32,
    crown: Crown,
    branch_count: u32,
    branches: [most_branches]Branch,
    leaf: Leaf,
    bark: Material,
    sways: f32,

    pub const most_branches = 3;
};

/// Branches that grow out of a stem, or out of the branches before them.
pub const Branch = extern struct {
    /// On each stem.
    count: f32,
    /// Where on the stem the first one is, from 0 to 1.
    from: f32,
    /// Between the stem and the lowest branch, and the topmost one.
    angle: f32,
    top_angle: f32,
    /// Compared with the stem. The first branches are compared with the height of the plant.
    length: f32,
    droop: f32,
    wander: f32,
    /// To the left and to the right only, instead of all around.
    in_rows: u32,
};

/// Leaves grow on the last branches.
pub const Leaf = extern struct {
    form: layout.LeafForm,
    length: f32,
    width: f32,
    /// Places with leaves on each metre, and how many leaves sit at each.
    on_metre: f32,
    together: u32,
    from: f32,
    angle: f32,
    droop: f32,
    /// How far a leaf bends down to its own tip.
    limp: f32,
    in_rows: u32,
    color: [3]f32,
    rough: f32,
    /// Dead ones that still hang, up to such a part of the crown.
    withered: [3]f32,
    withers: f32,
    /// Its kind is `plaster` when no leaves were scanned.
    sheet: Material,
    /// How many leaves are on it from left to right and from top to bottom.
    on_sheet: [2]u32,
    /// 1 if their tips point to the left on it, and not up.
    lies_on_sheet: u32,
};

/// How long the first branches are from the lowest to the topmost, which makes the shape of the whole.
pub const Crown = enum(u32) {
    round,
    dome,
    cone,
    flame,
    flat,
    even,

    /// 1 for the longest. `share` goes from the lowest branch, 0, to the topmost, 1.
    pub fn width(self: Crown, share: f32) f32 {
        const middle = share * 2 - 1;
        return switch (self) {
            .round => @sqrt(@max(0.06, 1 - middle * middle * 0.94)),
            .dome => @sqrt(@max(0.05, 1 - share * share * 0.95)),
            .cone => 1.04 - share,
            .flame => (0.55 + 0.45 * @min(1, share * 3)) * @sqrt(@max(0.03, 1 - share * 0.97)),
            .flat => 0.45 + 0.55 * share,
            .even => 1,
        };
    }
};

pub const most_kinds = layout.most_kinds;
/// In `Square.tree`.
pub const first_stone = most_kinds + 1;

pub const most_placed = 16384;

/// A plant that a map puts somewhere.
pub const Placed = extern struct {
    /// Where it comes out of the ground.
    foot: [3]f32,
    yaw: f32,
    /// Compared with a grown one.
    size: f32,
    kind: u32,
};

/// What a game says about its plants, in the memory that it shares with the engine.
pub const Share = extern struct {
    /// Squares along each side. Zero when nothing grows on hills.
    side: u32,
    /// Goes up when they were made again.
    version: u32,
    /// Blades on a square metre.
    dense: f32,
    kind_count: u32,
    kinds: [most_kinds]Plant,
    stone_count: u32,
    stones: [layout.most_stones]layout.Stone,
    herbs: [layout.most_herbs]layout.Herb,
    swards: [layout.most_swards]layout.Sward,
    squares: [most_squares * most_squares]Square,
    placed_count: u32,
    placed: [most_placed]Placed,

    /// Plants stay from one picture to the next.
    pub fn clear(_: *Share) void {}

    /// What the same game would only make again.
    pub fn lasting(self: *Share) [2][]u8 {
        const before_squares = std.mem.asBytes(self)[0..@offsetOf(Share, "squares")];
        // What a map puts somewhere is not among them, because the next match may have another map.
        return .{ before_squares, std.mem.sliceAsBytes(self.squares[0 .. @as(usize, self.side) * self.side]) };
    }

    /// Squares are counted from the middle of the world. Nothing grows outside of it.
    pub fn at(self: *const Share, x: i32, z: i32) Square {
        const side: i32 = @intCast(self.side);
        const column = x + @divFloor(side, 2);
        const row = z + @divFloor(side, 2);
        if (column < 0 or row < 0 or column >= side or row >= side) return .{};
        return self.squares[@intCast(row * side + column)];
    }
};
