//! Lets a few plants of every kind grow, and gives them to the GPU. All trees are copies of these.
const std = @import("std");
const vk = @import("vulkan");
const plants = @import("plants");
const layout = plants.layout;
const Grown = plants.Grown;

/// Of each kind, for each way to stand.
const models_each = 2;
const models_of_kind = models_each * layout.ways_to_stand;
const most_models = plants.most_kinds * models_of_kind;

pub const Forest = struct {
    kinds: vk.Buffer(layout.Kind),
    /// The same for the processor, which reads very slowly what is in the memory of the GPU.
    known: [plants.most_kinds]layout.Kind = undefined,
    models: vk.Buffer(layout.Model),
    sticks: vk.Buffer(layout.Stick),
    sprays: vk.Buffer(layout.Spray),
    bodies: vk.Buffer(layout.BodyCorner),
    /// Of all of them.
    highest: f32,

    pub fn init(gpa: std.mem.Allocator, gpu: *vk.Gpu, descriptions: []const plants.Plant) !Forest {
        var room: [most_models]Grown = undefined;
        const grown = room[0 .. descriptions.len * models_of_kind];
        try growAll(gpa, descriptions, grown);
        defer for (grown) |one| one.free(gpa);

        var stick_count: usize = 0;
        var spray_count: usize = 0;
        for (grown) |one| {
            stick_count += one.sticks.len;
            spray_count += one.sprays.len;
        }
        var self: Forest = .{
            .kinds = try .init(gpu, @max(1, descriptions.len), .gpu),
            .models = try .init(gpu, @max(1, grown.len), .gpu),
            .sticks = try .init(gpu, @max(1, stick_count), .gpu),
            .sprays = try .init(gpu, @max(1, spray_count), .gpu),
            .bodies = try .init(gpu, @max(1, grown.len) * layout.body_corners, .gpu),
            .highest = 0,
        };
        self.fill(descriptions, grown);
        return self;
    }

    pub fn free(self: *const Forest, gpu: *vk.Gpu) void {
        inline for (.{ self.kinds, self.models, self.sticks, self.sprays, self.bodies }) |buffer| buffer.free(gpu);
    }

    /// Each in a thread of its own, because a large tree takes a while.
    fn growAll(gpa: std.mem.Allocator, descriptions: []const plants.Plant, grown: []Grown) !void {
        var results: [most_models]anyerror!Grown = undefined;
        var threads: [most_models]?std.Thread = @splat(null);
        for (grown, 0..) |_, number| {
            const work = .{ gpa, &descriptions[number / models_of_kind], number, &results[number] };
            threads[number] = std.Thread.spawn(.{}, growOne, work) catch null;
            if (threads[number] == null) @call(.auto, growOne, work);
        }
        for (threads) |thread| if (thread) |running| running.join();
        for (grown, results[0..grown.len]) |*one, result| one.* = try result;
    }

    fn growOne(gpa: std.mem.Allocator, plant: *const plants.Plant, number: usize, result: *anyerror!Grown) void {
        const stand: plants.Stand = @fromBackingInt(@as(u2, @intCast(number % models_of_kind / models_each)));
        result.* = plants.grow(gpa, plant, stand, number);
    }

    fn fill(self: *Forest, descriptions: []const plants.Plant, grown: []const Grown) void {
        var stick: usize = 0;
        var spray: usize = 0;
        for (grown, self.models.items[0..grown.len], 0..) |one, *model, number| {
            @memcpy(self.sticks.items[stick..][0..one.sticks.len], one.sticks);
            @memcpy(self.sprays.items[spray..][0..one.sprays.len], one.sprays);
            const first_corner = number * layout.body_corners;
            @memcpy(self.bodies.items[first_corner..][0..layout.body_corners], &one.body);
            model.* = .{
                .sticks = self.sticks.address.plus(stick),
                .sprays = self.sprays.address.plus(spray),
                .stick_count = @intCast(one.sticks.len),
                .spray_count = @intCast(one.sprays.len),
                .height = one.height,
                .reach = one.reach,
                .leaves_from = one.leaves_from,
                .middle = one.middle,
                .body = self.bodies.address.plus(first_corner),
            };
            stick += one.sticks.len;
            spray += one.sprays.len;
        }
        const known = self.known[0..descriptions.len];
        for (descriptions, known, 0..) |plant, *kind, number| {
            const models = grown[number * models_of_kind ..][0..models_of_kind];
            kind.* = describe(plant, models);
            kind.models = self.models.address.plus(number * models_of_kind);
            self.highest = @max(self.highest, kind.height * plants.most_size);
        }
        @memcpy(self.kinds.items[0..known.len], known);
    }

    /// How much light a metre of this crown takes away, as a power of e.
    fn denseOf(leaf: plants.Leaf, model: *const Grown) f32 {
        const leaves: f32 = @floatFromInt(model.sprays.len * leaf.together);
        const ball = 4.0 / 3.0 * std.math.pi * model.reach * model.reach * (model.height - model.leaves_from) / 2;
        return leaves * leaf.length * leaf.width * layout.leaf_fills * plants.leaves_hide / ball;
    }

    fn describe(plant: plants.Plant, models: []const Grown) layout.Kind {
        var height: f32 = 0;
        var reach: f32 = 0;
        for (models) |model| {
            height = @max(height, model.height);
            reach = @max(reach, model.reach);
        }
        return .{
            .models = .nowhere,
            .models_each = models_each,
            .leaf_form = plant.leaf.form,
            .leaf_length = plant.leaf.length,
            .leaf_width = plant.leaf.width,
            .together = plant.leaf.together,
            .limp = plant.leaf.limp,
            .leaf_color = plant.leaf.color,
            .leaf_rough = plant.leaf.rough,
            .withered = plant.leaf.withered,
            .withers = plant.leaf.withers,
            .bark = plant.bark,
            .sheet = plant.leaf.sheet,
            .on_sheet = plant.leaf.on_sheet,
            .lies_on_sheet = plant.leaf.lies_on_sheet,
            .sways = plant.sways,
            .height = height,
            .reach = reach,
            .dense = denseOf(plant.leaf, &models[0]),
            .leaves_from = @max(0, models[0].leaves_from),
        };
    }
};
