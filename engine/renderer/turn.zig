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
    /// Which of all turns this is.
    place: usize,
    list: vk.CommandList,
    /// The number of its last picture among all work, and 0 before the first one.
    work: u64 = 0,
    /// Says that the window's image is free.
    acquired: c.VkSemaphore,
    clock: Clock,
    /// When it was known that this picture can be made, when that began, and when the GPU had it. In nanoseconds.
    ready_at: i96 = 0,
    began_at: i96 = 0,
    given_at: i96 = 0,

    frame: vk.Buffer(shaders.Frame),
    boxes: vk.Buffer(shaders.Box),
    /// Everything made of triangles that the picture may show.
    things: vk.Buffer(shaders.Thing) = .{},
    /// Mistakes that the GPU found in the picture.
    broken: vk.Buffer(shaders.Broken),
    /// What each piece of the world needs for this picture, handed out by a `Room`.
    room: vk.Buffer(u8),

    pub fn init(gpu: *vk.Gpu, place: usize) !Turn {
        return .{
            .place = place,
            .list = try .init(gpu),
            .acquired = try gpu.semaphore(),
            .clock = try .init(gpu),
            .frame = try .init(gpu, 1, .gpu),
            .boxes = try .init(gpu, bridge.max_boxes, .gpu),
            .broken = try .init(gpu, 1, .cpu),
            .room = try .init(gpu, room_size, .gpu),
        };
    }

    pub fn free(self: Turn, gpu: *vk.Gpu) void {
        self.list.free(gpu);
        self.clock.free(gpu);
        vk.device.DestroySemaphore(gpu.device, self.acquired, null);
        inline for (.{ self.frame, self.boxes, self.things, self.broken, self.room }) |buffer| buffer.free(gpu);
    }
};
