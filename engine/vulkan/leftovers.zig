//! What nobody needs any more, although the GPU may still be reading it.
const std = @import("std");
const vk = @import("vulkan.zig");
const Memory = @import("memory.zig").Memory;
const c = vk.c;
const device = vk.device;

pub const Leftover = union(enum) {
    buffer: c.VkBuffer,
    image: c.VkImage,
    view: c.VkImageView,
    memory: Memory,
    pipeline: c.VkPipeline,

    fn destroy(self: Leftover, gpu: *vk.Gpu) void {
        switch (self) {
            .buffer => |buffer| device.DestroyBuffer(gpu.device, buffer, null),
            .image => |image| device.DestroyImage(gpu.device, image, null),
            .view => |view| device.DestroyImageView(gpu.device, view, null),
            .memory => |memory| memory.giveBack(gpu),
            .pipeline => |pipeline| device.DestroyPipeline(gpu.device, pipeline, null),
        }
    }
};

pub const Leftovers = struct {
    /// The oldest first.
    waiting: std.Deque(struct { what: Leftover, after: u64 }) = .empty,

    /// It is destroyed when the work with this number is done. If there is no room to remember it, it stays until the program ends.
    pub fn add(self: *Leftovers, gpu: *vk.Gpu, what: Leftover, after: u64) void {
        self.waiting.pushBack(gpu.gpa, .{ .what = what, .after = after }) catch {};
    }

    pub fn destroyUntil(self: *Leftovers, gpu: *vk.Gpu, done: u64) void {
        while (self.waiting.front()) |oldest| {
            if (oldest.after > done) return;
            oldest.what.destroy(gpu);
            _ = self.waiting.popFront();
        }
    }

    /// Nothing may be running any more.
    pub fn free(self: *Leftovers, gpu: *vk.Gpu) void {
        self.destroyUntil(gpu, std.math.maxInt(u64));
        self.waiting.deinit(gpu.gpa);
    }
};
