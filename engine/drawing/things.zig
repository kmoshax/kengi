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
    /// One for each thing, and that for one view after the other. The GPU writes them.
    draws: vk.Buffer(Draw) = .{},

    /// Things that were added one after the other, so that they can be drawn at once.
    pub const Range = struct { first: u32 = 0, count: u32 = 0 };

    pub fn free(self: *Things, gpu: *vk.Gpu) void {
        self.list.deinit(self.gpa);
        self.draws.free(gpu);
    }

    /// For the next picture.
    pub fn forget(self: *Things) void {
        self.list.clearRetainingCapacity();
    }

    pub fn add(self: *Things, things: []const Thing) !Range {
        const first = self.count();
        try self.list.appendSlice(self.gpa, things);
        return self.since(first);
    }

    pub fn count(self: *const Things) u32 {
        return @intCast(self.list.items.len);
    }

    /// All that were added after there were so many.
    pub fn since(self: *const Things, first: u32) Range {
        return .{ .first = first, .count = self.count() - first };
    }

    /// Tells the shaders about all of them.
    pub fn describe(self: *Things, gpu: *vk.Gpu, room: *Room, frame: *shaders.Frame) !void {
        const here = room.take(Thing, self.list.items.len) orelse return error.NoRoom;
        @memcpy(here.items, self.list.items);

        const needed = self.list.items.len * shaders.views;
        if (self.draws.items.len < needed) {
            const larger: vk.Buffer(Draw) = try .init(gpu, try std.math.ceilPowerOfTwo(usize, needed), .gpu);
            self.draws.free(gpu);
            self.draws = larger;
        }
        frame.things = here.address;
        frame.thing_count = self.count();
        frame.draws = self.draws.address;
    }
};
