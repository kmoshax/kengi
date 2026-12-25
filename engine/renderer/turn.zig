const std = @import("std");
const shaders = @import("shaders");
const bridge = @import("bridge");
const vk = @import("vulkan");
const Clock = @import("clock.zig").Clock;
const c = vk.c;

/// Bytes. Most of it is for the bones and faces of a crowd.
const room_size = 12 * 1024 * 1024;

/// What belongs to one picture while the GPU may still be drawing it.
pub const Turn = struct {
    list: vk.CommandList,
    done: c.VkFence = null,
    /// Says that the window's image is free.
    acquired: c.VkSemaphore,
    clock: Clock,
    used: bool = false,

    /// The picture, and then each shadow map.
    frames: vk.Buffer(shaders.Frame),
    boxes: vk.Buffer(shaders.Box),
    panels: vk.Buffer(shaders.Panel),
    /// Mistakes that the GPU found in the picture.
    broken: vk.Buffer(shaders.Broken),
    /// What each piece of the world needs for this picture, handed out by a `Room`.
    room: vk.Buffer(u8),

    pub fn init(gpu: *vk.Gpu) !Turn {
        var self: Turn = .{
            .list = try .init(gpu),
            .acquired = try gpu.semaphore(),
            .clock = try .init(gpu),
            .frames = try .init(gpu, 1 + shaders.shadow_maps, .gpu),
            .boxes = try .init(gpu, bridge.max_boxes, .gpu),
            .panels = try .init(gpu, bridge.max_panels, .gpu),
            .broken = try .init(gpu, 1, .cpu),
            .room = try .init(gpu, room_size, .gpu),
        };
        try vk.check(vk.device.CreateFence(gpu.device, &.{
            .sType = c.VK_STRUCTURE_TYPE_FENCE_CREATE_INFO,
            .flags = c.VK_FENCE_CREATE_SIGNALED_BIT,
        }, null, &self.done));
        return self;
    }

    pub fn free(self: Turn, gpu: *vk.Gpu) void {
        self.list.free(gpu);
        self.clock.free(gpu);
        vk.device.DestroyFence(gpu.device, self.done, null);
        vk.device.DestroySemaphore(gpu.device, self.acquired, null);
        inline for (.{ self.frames, self.boxes, self.panels, self.broken, self.room }) |buffer| buffer.free(gpu);
    }

    pub fn wait(self: *const Turn, gpu: *vk.Gpu) !void {
        try vk.check(vk.device.WaitForFences(gpu.device, 1, &self.done, 1, std.math.maxInt(u64)));
    }

    pub fn start(self: *Turn, gpu: *vk.Gpu) !void {
        try vk.check(vk.device.ResetFences(gpu.device, 1, &self.done));
        self.used = true;
        self.broken.items[0] = .{};
    }
};
