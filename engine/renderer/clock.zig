const std = @import("std");
const vk = @import("vulkan");
const c = vk.c;

/// What the GPU is timed on, in the order it is drawn.
pub const Part = enum { pieces, shadows, light, solid, lit, clear, gather, finish, flat };
const part_count = std.enums.values(Part).len;

/// Milliseconds.
pub const Times = struct {
    parts: std.enums.EnumArray(Part, f32) = .initFill(0),
    total: f32 = 0,
    /// What the CPU took to prepare it.
    cpu: f32 = 0,
    /// How long ago the player's hands were read when it was finished.
    age: f32 = 0,

    pub fn add(self: *Times, other: Times) void {
        for (&self.parts.values, other.parts.values) |*all, part| all.* += part;
        self.total += other.total;
        self.cpu += other.cpu;
        self.age += other.age;
    }

    pub fn dividedBy(self: Times, count: f32) Times {
        var result = self;
        for (&result.parts.values) |*part| part.* /= count;
        result.total /= count;
        result.cpu /= count;
        result.age /= count;
        return result;
    }
};

/// The times of many pictures of the same place.
pub const Measured = struct {
    average: Times,
    /// The average of the quickest quarter. Other programs on the same computer hold up some pictures, but hardly those.
    quickest: Times,

    pub fn of(times: []Times) Measured {
        std.mem.sortUnstable(Times, times, {}, isQuicker);
        return .{ .average = averageOf(times), .quickest = averageOf(times[0..@max(1, times.len / 4)]) };
    }

    fn isQuicker(_: void, one: Times, other: Times) bool {
        return one.total < other.total;
    }

    fn averageOf(times: []const Times) Times {
        var all: Times = .{};
        for (times) |one| all.add(one);
        return all.dividedBy(@floatFromInt(times.len));
    }
};

/// Measures one picture on the GPU: when it began, and when each part was done.
pub const Clock = struct {
    pool: c.VkQueryPool = null,

    const marks = part_count + 1;

    pub fn init(gpu: *vk.Gpu) !Clock {
        var self: Clock = .{};
        try vk.check(vk.device.CreateQueryPool(gpu.device, &.{
            .sType = c.VK_STRUCTURE_TYPE_QUERY_POOL_CREATE_INFO,
            .queryType = c.VK_QUERY_TYPE_TIMESTAMP,
            .queryCount = marks,
        }, null, &self.pool));
        return self;
    }

    pub fn free(self: Clock, gpu: *vk.Gpu) void {
        vk.device.DestroyQueryPool(gpu.device, self.pool, null);
    }

    pub fn start(self: Clock, commands: c.VkCommandBuffer) void {
        vk.device.CmdResetQueryPool(commands, self.pool, 0, marks);
        self.mark(commands, 0);
    }

    pub fn finish(self: Clock, commands: c.VkCommandBuffer, part: Part) void {
        self.mark(commands, @as(u32, @backingInt(part)) + 1);
    }

    fn mark(self: Clock, commands: c.VkCommandBuffer, number: u32) void {
        vk.device.CmdWriteTimestamp2(commands, c.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT, self.pool, number);
    }

    /// Nothing while the picture is not finished.
    pub fn read(self: Clock, gpu: *vk.Gpu) ?Times {
        var at: [marks]u64 = undefined;
        const flags = c.VK_QUERY_RESULT_64_BIT;
        const result = vk.device.GetQueryPoolResults(gpu.device, self.pool, 0, marks, @sizeOf(@TypeOf(at)), &at, @sizeOf(u64), flags);
        if (result != c.VK_SUCCESS) return null;

        var times: Times = .{};
        for (&times.parts.values, at[0..part_count], at[1..]) |*part, began, ended| {
            part.* = @as(f32, @floatFromInt((ended -% began) & gpu.clock_bits)) * gpu.clock / std.time.ns_per_ms;
            times.total += part.*;
        }
        return times;
    }
};
