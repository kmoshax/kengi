const std = @import("std");
const shaders = @import("shaders");
const vk = @import("vulkan");
const Room = @import("room.zig").Room;
const Draw = shaders.Draw;
const Thing = shaders.Thing;

/// Everything made of triangles that one picture may show. Pieces add it, and shaders/things.slang decides for each view.
pub const Things = struct {
    gpa: std.mem.Allocator,
    list: std.ArrayList(Thing) = .empty,
    groups: [shaders.most_groups]shaders.Group = undefined,
    group_count: u32 = 0,
    /// For each of the `choices` one for each thing, and for each group how many of them there are. The GPU writes both.
    draws: vk.Buffer(Draw) = .{},
    counts: vk.Buffer(u32) = .{},
    /// How far away the picture is, for the GPU alone.
    farthest: vk.Buffer(f32) = .{},

    /// Things that follow one another and are drawn at once.
    pub const Range = struct { first: u32 = 0, count: u32 = 0, group: u32 = 0, looks: Looks = .solid };
    pub const Looks = enum { solid, clear };

    pub fn free(self: *Things, gpu: *vk.Gpu) void {
        self.list.deinit(self.gpa);
        self.draws.free(gpu);
        self.counts.free(gpu);
        self.farthest.free(gpu);
    }

    /// For the next picture.
    pub fn forget(self: *Things) void {
        self.list.clearRetainingCapacity();
        self.group_count = 0;
    }

    /// Whoever adds some says with `since` that they belong together.
    pub fn add(self: *Things, things: []const Thing) !void {
        try self.list.appendSlice(self.gpa, things);
    }

    pub fn count(self: *const Things) u32 {
        return @intCast(self.list.items.len);
    }

    /// All that were added after there were so many.
    pub fn since(self: *Things, first: u32, looks: Looks) !Range {
        return self.together(first, self.count() - first, looks);
    }

    pub fn together(self: *Things, first: u32, number: u32, looks: Looks) !Range {
        if (number == 0) return .{};
        if (self.group_count == self.groups.len) return error.NoRoom;
        const group = self.group_count;
        self.groups[group] = .{ .first = first, .is_clear = @intFromBool(looks == .clear) };
        self.group_count += 1;
        for (self.list.items[first..][0..number]) |*thing| thing.group = group;
        return .{ .first = first, .count = number, .group = group, .looks = looks };
    }

    /// Tells the shaders about all of them. `told` is where the GPU reads them in this picture, and grows with them.
    pub fn describe(self: *Things, gpu: *vk.Gpu, room: *Room, told: *vk.Buffer(Thing), frame: *shaders.Frame) !void {
        try enlarge(Thing, gpu, told, self.list.items.len);
        @memcpy(told.items[0..self.list.items.len], self.list.items);
        const groups = room.take(shaders.Group, self.group_count) orelse return error.NoRoom;
        @memcpy(groups.items, self.groups[0..self.group_count]);
        try enlarge(Draw, gpu, &self.draws, self.list.items.len * shaders.choices);
        try enlarge(u32, gpu, &self.counts, shaders.most_groups * shaders.choices);
        try enlarge(f32, gpu, &self.farthest, 2 * shaders.farthest_numbers);

        frame.things = told.address;
        frame.thing_count = self.count();
        frame.groups = groups.address;
        frame.draws = self.draws.address;
        frame.group_counts = self.counts.address;
        frame.farthest = self.farthest.address;
    }

    /// Those of a group that were chosen. Only what is clear has places in between with nothing to draw.
    pub fn draw(self: *const Things, commands: vk.c.VkCommandBuffer, choice: usize, things: Range) void {
        const size = @sizeOf(Draw);
        const first = (choice * self.count() + things.first) * size;
        switch (things.looks) {
            .clear => vk.device.CmdDrawIndexedIndirect(commands, self.draws.handle, first, things.count, size),
            .solid => {
                const counted_at = (choice * shaders.most_groups + things.group) * @sizeOf(u32);
                vk.device.CmdDrawIndexedIndirectCount(commands, self.draws.handle, first, self.counts.handle, counted_at, things.count, size);
            },
        }
    }

    fn enlarge(comptime Item: type, gpu: *vk.Gpu, buffer: *vk.Buffer(Item), needed: usize) !void {
        if (buffer.items.len >= needed) return;
        const larger: vk.Buffer(Item) = try .init(gpu, try std.math.ceilPowerOfTwo(usize, needed), .gpu);
        buffer.free(gpu);
        buffer.* = larger;
    }
};
