const std = @import("std");
const shaders = @import("shaders");
const vk = @import("vulkan");
const plants = @import("plants");
const Forest = @import("forest.zig").Forest;
const Patterns = @import("patterns.zig").Patterns;
const layout = plants.layout;

/// The picture, and each shadow map that trees are drawn into.
pub const views = 1 + layout.shadow_maps_with_trees;

/// Everything that grows, on the GPU.
pub const Garden = struct {
    version: u32,
    side: u32,
    squares: vk.Buffer(plants.Square),
    herbs: vk.Buffer(layout.Herb),
    swards: vk.Buffer(layout.Sward),
    /// The colour of the first sward, all herbs together.
    color: [3]f32,
    stones: vk.Buffer(layout.Stone),
    lights: vk.Buffer(layout.Around),
    roofs: vk.Buffer(u32),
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

        var chosen: [views]Choice = undefined;
        const all: vk.Buffer(layout.Chosen) = try .init(gpu, views, .gpu);
        for (&chosen, all.items, 0..) |*choice, *view, number| {
            choice.* = try .init(gpu, &patterns, number == 0);
            view.* = choice.describe();
        }

        const corners = layout.near_squares + 1;
        return .{
            .version = share.version,
            .side = share.side,
            .squares = try .with(gpu, share.squares[0 .. @as(usize, share.side) * share.side]),
            .herbs = try .with(gpu, &share.herbs),
            .swards = try .with(gpu, &share.swards),
            .color = colorOf(share.herbs[share.swards[0].first..][0..share.swards[0].count]),
            .stones = try .with(gpu, &share.stones),
            .lights = try .init(gpu, corners * corners, .gpu),
            .roofs = try .init(gpu, @as(usize, share.side) * share.side, .gpu),
            .patches = try .init(gpu, layout.near_patches * layout.near_patches, .gpu),
            .sown = try .init(gpu, layout.first_sown + layout.most_sown, .gpu),
            .blades = try .init(gpu, layout.most_blades, .gpu),
            .forest = try .init(gpa, gpu, share.kinds[0..share.kind_count]),
            .indices = try .with(gpu, patterns.indices),
            .chosen = chosen,
            .views = all,
        };
    }

    pub fn free(self: *Garden, gpu: *vk.Gpu) void {
        inline for (.{ self.squares, self.herbs, self.swards, self.stones, self.lights, self.roofs, self.patches, self.sown, self.blades, self.indices, self.views }) |buffer| buffer.free(gpu);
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

/// Room for what the GPU chooses.
pub const Choice = struct {
    draws: vk.Buffer(shaders.Draw),
    tiles: vk.Buffer(u32),
    trees: vk.Buffer(layout.Tree),
    bunches: vk.Buffer(u32),

    fn init(gpu: *vk.Gpu, patterns: *const Patterns, is_picture: bool) !Choice {
        const tiles_across = plants.most_squares / layout.tile_squares;
        return .{
            .draws = try .with(gpu, &patterns.draws),
            .tiles = try .init(gpu, 4 + tiles_across * tiles_across, .gpu),
            .trees = try .init(gpu, if (is_picture) 1 << 18 else 1 << 16, .gpu),
            .bunches = try .init(gpu, layout.drawn_count * @as(usize, if (is_picture) 1 << 18 else 1 << 16), .gpu),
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
            .bunch_room = @intCast(self.bunches.items.len / layout.drawn_count),
            .tree_room = @intCast(self.trees.items.len),
        };
    }
};
