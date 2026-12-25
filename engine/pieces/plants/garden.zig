const std = @import("std");
const shaders = @import("shaders");
const vk = @import("vulkan");
const plants = @import("plants");
const Forest = @import("forest.zig").Forest;
const Placing = @import("placing.zig").Placing;
const Patterns = @import("patterns.zig").Patterns;
const layout = plants.layout;

/// The picture, and each shadow map that trees are drawn into.
pub const views = 1 + layout.shadow_maps_with_trees;

/// Everything that grows, on the GPU.
pub const Garden = struct {
    version: u32,
    side: u32,
    placed_count: u32,
    placed: vk.Buffer(layout.Placed),
    squares: vk.Buffer(plants.Square),
    herbs: vk.Buffer(layout.Herb),
    swards: vk.Buffer(layout.Sward),
    /// The colour of the first sward, all herbs together.
    color: [3]f32,
    stones: vk.Buffer(layout.Stone),
    lights: vk.Buffer(layout.Around),
    roofs: vk.Buffer(u32),
    roofs_side: u32,
    /// Between which heights all crowns are.
    crowns: [2]f32,
    patches: vk.Buffer(layout.Patch),
    sown: vk.Buffer(u32),
    blades: vk.Buffer(layout.Blade),

    forest: Forest,
    indices: vk.Buffer(u32),
    chosen: [views]Choice,
    /// The addresses of those.
    views: vk.Buffer(layout.Chosen),

    pub fn init(gpa: std.mem.Allocator, gpu: *vk.Gpu, share: *const plants.Share) !Garden {
        const patterns: Patterns = try .init(gpa);
        defer patterns.free(gpa);

        const forest: Forest = try .init(gpa, gpu, share.kinds[0..share.kind_count]);
        const placing: Placing = try .init(gpa, share.placed[0..share.placed_count], forest.kinds.items[0..share.kind_count]);
        defer placing.free(gpa);

        const squares = share.squares[0 .. @as(usize, share.side) * share.side];
        const need: Need = .{ .trees = countTrees(squares) + share.placed_count, .has_blades = share.side > 0 };
        var chosen: [views]Choice = undefined;
        const all: vk.Buffer(layout.Chosen) = try .init(gpu, views, .gpu);
        for (&chosen, all.items, 0..) |*choice, *view, number| {
            choice.* = try .init(gpu, &patterns, need, number == 0);
            view.* = choice.describe();
        }

        // Whoever sows nothing pays nothing for blades.
        const corners: usize = if (need.has_blades) layout.near_squares + 1 else 1;
        const patches: usize = if (need.has_blades) layout.near_patches else 1;
        return .{
            .version = share.version,
            .side = share.side,
            .placed_count = share.placed_count,
            .placed = try .with(gpu, orOne(layout.Placed, placing.plants)),
            .squares = try .with(gpu, orOne(plants.Square, squares)),
            .herbs = try .with(gpu, &share.herbs),
            .swards = try .with(gpu, &share.swards),
            .color = colorOf(share.herbs[share.swards[0].first..][0..share.swards[0].count]),
            .stones = try .with(gpu, &share.stones),
            .lights = try .init(gpu, corners * corners, .gpu),
            .roofs = if (share.side > 0) try .init(gpu, squares.len, .gpu) else try .with(gpu, orOne(u32, placing.roofs)),
            .roofs_side = if (share.side > 0) share.side else placing.side,
            .crowns = if (share.side > 0) .{ -1e9, 1e9 } else placing.crowns,
            .patches = try .init(gpu, patches * patches, .gpu),
            .sown = try .init(gpu, layout.first_sown + @as(usize, if (need.has_blades) layout.most_sown else 0), .gpu),
            .blades = try .init(gpu, @as(usize, if (need.has_blades) layout.most_blades else 1), .gpu),
            .forest = forest,
            .indices = try .with(gpu, patterns.indices),
            .chosen = chosen,
            .views = all,
        };
    }

    pub fn free(self: *Garden, gpu: *vk.Gpu) void {
        inline for (.{ self.placed, self.squares, self.herbs, self.swards, self.stones, self.lights, self.roofs, self.patches, self.sown, self.blades, self.indices, self.views }) |buffer| buffer.free(gpu);
        for (self.chosen) |choice| choice.free(gpu);
        self.forest.free(gpu);
    }

    pub fn describe(self: *const Garden, share: *const plants.Share, eye: [3]f32) layout.Plants {
        const half = layout.near_squares / 2;
        return .{
            .squares = self.squares.address.as(u32),
            .side = self.side,
            .dense = share.dense,
            .herbs = self.herbs.address,
            .swards = self.swards.address,
            .chosen = self.views.address,
            .roofs = self.roofs.address,
            .roofs_side = self.roofs_side,
            .roofs_from = self.crowns[0],
            .roofs_to = self.crowns[1],
            .roof_size = if (self.side > 0) layout.square else layout.fine_roof,
            .placed = self.placed.address,
            .kinds = self.forest.kinds.address,
            .stones = self.stones.address,
            .highest = self.forest.highest,
            .lights = self.lights.address,
            .corner = .{ squareOf(eye[0]) - half, squareOf(eye[2]) - half },
            .patches = self.patches.address,
            .sown = self.sown.address,
            .blades = self.blades.address,
        };
    }

    /// How many groups of 64 tiles, which lie in rings around the eye, reach everything that a view may show.
    pub fn tileGroups(self: *const Garden, frame: *const shaders.Frame, view: u32) u32 {
        const wide: f32 = layout.tile_squares * layout.square;
        const most: f32 = plants.most_squares / layout.tile_squares;
        var rings: f32 = most / 2;
        if (view > 0) {
            // The lower the sun, the longer a map is on the ground, and the farther away trees throw their shadows into it.
            const longer = 1 / @max(frame.sun_direction[1], 0.15);
            const reach = shaders.finest_shadow * std.math.pow(f32, shaders.shadow_growth, @floatFromInt(view - 1));
            rings = @min(rings, @ceil((reach * 1.5 + self.forest.highest) * longer * 1.5 / wide));
        }
        const across: u32 = @intFromFloat(rings * 2 + 1);
        return across * across / 64 + 1;
    }

    fn countTrees(squares: []const plants.Square) usize {
        var count: usize = 0;
        for (squares) |square| count += @intFromBool(square.tree > 0);
        return count;
    }

    /// A buffer cannot be empty.
    fn orOne(comptime Item: type, items: []const Item) []const Item {
        return if (items.len > 0) items else &.{std.mem.zeroes(Item)};
    }

    fn squareOf(place: f32) i32 {
        return @intFromFloat(@floor(place / layout.square));
    }

    fn colorOf(herbs: []const layout.Herb) [3]f32 {
        var sum: @Vector(3, f32) = @splat(0);
        var before: f32 = 0;
        for (herbs) |herb| {
            sum += @as(@Vector(3, f32), herb.color) * @as(@Vector(3, f32), @splat(herb.until - before));
            before = herb.until;
        }
        return sum;
    }
};

/// What a garden is made of.
const Need = struct { trees: usize, has_blades: bool };

/// Room for what the GPU chooses.
pub const Choice = struct {
    draws: vk.Buffer(shaders.Draw),
    tiles: vk.Buffer(u32),
    trees: vk.Buffer(layout.Tree),
    bunches: vk.Buffer(u32),
    parts: [layout.drawn_count + 1]u32,

    fn init(gpu: *vk.Gpu, patterns: *const Patterns, need: Need, is_picture: bool) !Choice {
        const tree_room = @min(@max(need.trees, 1), @as(usize, if (is_picture) 1 << 18 else 1 << 16));
        const parts = partsFor(tree_room);
        const tiles_across: usize = if (need.has_blades) plants.most_squares / layout.tile_squares else 0;
        return .{
            .draws = try .with(gpu, &patterns.draws),
            .tiles = try .init(gpu, 4 + tiles_across * tiles_across, .gpu),
            .trees = try .init(gpu, tree_room, .gpu),
            .bunches = try .init(gpu, parts[layout.drawn_count], .gpu),
            .parts = parts,
        };
    }

    /// Where the bunches of each kind of thing begin, one after the other.
    fn partsFor(tree_room: usize) [layout.drawn_count + 1]u32 {
        var parts: [layout.drawn_count + 1]u32 = undefined;
        var end: u32 = 0;
        for (parts[0..layout.drawn_count], 0..) |*part, number| {
            part.* = end;
            end += @intCast(roomFor(@fromBackingInt(@as(u32, @intCast(number))), tree_room));
        }
        parts[layout.drawn_count] = end;
        return parts;
    }

    fn roomFor(drawn: layout.Drawn, tree_room: usize) usize {
        return switch (drawn) {
            .blades_near, .blades_far, .stalks => 0,
            .leaves_near, .leaves_middle, .leaves_far, .sticks_thin => @min((1 << 14) + tree_room * 64, 1 << 18),
            .sticks_round => @min(tree_room * layout.most_round_sticks / layout.round_sticks, 1 << 16),
            .bodies_fine, .bodies_middle, .bodies_coarse, .stones_near, .stones_far => tree_room,
        };
    }

    fn free(self: Choice, gpu: *vk.Gpu) void {
        inline for (.{ self.draws, self.tiles, self.trees, self.bunches }) |buffer| buffer.free(gpu);
    }

    fn describe(self: *const Choice) layout.Chosen {
        return .{
            .draws = self.draws.address,
            .tiles = self.tiles.address,
            .trees = self.trees.address,
            .bunches = self.bunches.address,
            .parts = self.parts,
            .tree_room = @intCast(self.trees.items.len),
        };
    }
};
