//! Lets a few plants of every kind grow, and gives them to the GPU. All trees are copies of these.
const std = @import("std");
const vk = @import("vulkan");
const plants = @import("plants");
const layout = plants.layout;
const Grown = plants.Grown;

/// Of each kind.
const models_each = 4;
const most_models = plants.most_kinds * models_each;

pub const Forest = struct {
    kinds: vk.Buffer(layout.Kind),
    models: vk.Buffer(layout.Model),
    sticks: vk.Buffer(layout.Stick),
    sprays: vk.Buffer(layout.Spray),
    /// Of all of them.
    highest: f32,

    pub fn init(gpa: std.mem.Allocator, gpu: *vk.Gpu, descriptions: []const plants.Plant) !Forest {
        var room: [most_models]Grown = undefined;
        const grown = room[0 .. descriptions.len * models_each];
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
            .highest = 0,
        };
        self.fill(descriptions, grown);
        return self;
    }

    pub fn free(self: *const Forest, gpu: *vk.Gpu) void {
        inline for (.{ self.kinds, self.models, self.sticks, self.sprays }) |buffer| buffer.free(gpu);
    }

    /// Each in a thread of its own, because a large tree takes a while.
    fn growAll(gpa: std.mem.Allocator, descriptions: []const plants.Plant, grown: []Grown) !void {
        var results: [most_models]anyerror!Grown = undefined;
        var threads: [most_models]?std.Thread = @splat(null);
        for (grown, 0..) |_, number| {
            const work = .{ gpa, &descriptions[number / models_each], number, &results[number] };
            threads[number] = std.Thread.spawn(.{}, growOne, work) catch null;
            if (threads[number] == null) @call(.auto, growOne, work);
        }
        for (threads) |thread| if (thread) |running| running.join();
        for (grown, results[0..grown.len]) |*one, result| one.* = try result;
    }

    fn growOne(gpa: std.mem.Allocator, plant: *const plants.Plant, seed: usize, result: *anyerror!Grown) void {
        result.* = plants.grow(gpa, plant, seed);
    }

    fn fill(self: *Forest, descriptions: []const plants.Plant, grown: []const Grown) void {
        var stick: usize = 0;
        var spray: usize = 0;
        for (grown, self.models.items[0..grown.len]) |one, *model| {
            @memcpy(self.sticks.items[stick..][0..one.sticks.len], one.sticks);
            @memcpy(self.sprays.items[spray..][0..one.sprays.len], one.sprays);
            model.* = .{
                .sticks = self.sticks.address.plus(stick),
                .sprays = self.sprays.address.plus(spray),
                .stick_count = @intCast(one.sticks.len),
                .spray_count = @intCast(one.sprays.len),
                .height = one.height,
                .reach = one.reach,
                .leaves_from = one.leaves_from,
            };
            stick += one.sticks.len;
            spray += one.sprays.len;
        }
        for (descriptions, self.kinds.items[0..descriptions.len], 0..) |plant, *kind, number| {
            const models = grown[number * models_each ..][0..models_each];
            kind.* = describe(plant, models);
            kind.models = self.models.address.plus(number * models_each);
            self.highest = @max(self.highest, kind.height * plants.most_size);
        }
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
            .model_count = models_each,
            .leaf_form = plant.leaf.form,
            .leaf_length = plant.leaf.length,
            .leaf_width = plant.leaf.width,
            .together = plant.leaf.together,
            .limp = plant.leaf.limp,
            .leaf_color = plant.leaf.color,
            .leaf_rough = plant.leaf.rough,
            .bark_color = plant.bark_color,
            .furrow = plant.furrow,
            .sways = plant.sways,
            .height = height,
            .reach = reach,
        };
    }
};
