//! Brings pixels to the GPU without stopping it. They wait in one buffer that is filled around and around, and are copied at the
//! beginning of the next work.
const std = @import("std");
const vk = @import("vulkan.zig");
const c = vk.c;

const ring_size = 32 << 20;
/// Of any start of a copy. The largest block of a packed picture.
const alignment = 16;

/// Of one image.
pub const max_levels = 14;

pub const Uploads = struct {
    ring: vk.Buffer(u8),
    /// All bytes that ever went into the ring, and how many of them nobody reads any more.
    filled: u64 = 0,
    emptied: u64 = 0,
    /// Copies that belong to no work yet.
    copies: std.ArrayList(Copy) = .empty,
    /// How far the ring was filled for each work that may still read it, the oldest first.
    given: std.Deque(struct { filled: u64, work: u64 }) = .empty,

    const Copy = struct { from: c.VkBuffer, to: vk.Image, regions: [max_levels]c.VkBufferImageCopy2, count: u32 };

    pub fn init(gpu: *vk.Gpu) !Uploads {
        return .{ .ring = try .init(gpu, ring_size, .gpu) };
    }

    pub fn free(self: *Uploads, gpu: *vk.Gpu) void {
        self.ring.free(gpu);
        self.copies.deinit(gpu.gpa);
        self.given.deinit(gpu.gpa);
    }

    /// Fills an image. Each region says where in `bytes` it begins.
    pub fn send(self: *Uploads, gpu: *vk.Gpu, bytes: []const u8, to: vk.Image, regions: []const c.VkBufferImageCopy2) !void {
        try self.copies.ensureUnusedCapacity(gpu.gpa, 1);
        var copy: Copy = .{ .from = self.ring.handle, .to = to, .regions = undefined, .count = @intCast(regions.len) };
        @memcpy(copy.regions[0..regions.len], regions);

        if (bytes.len > ring_size) {
            const own: vk.Buffer(u8) = try .with(gpu, bytes);
            own.free(gpu);
            copy.from = own.handle;
        } else {
            const at = try self.take(gpu, bytes.len);
            @memcpy(self.ring.items[at..][0..bytes.len], bytes);
            for (copy.regions[0..regions.len]) |*region| region.bufferOffset += at;
        }
        self.copies.appendAssumeCapacity(copy);
    }

    /// Where so many bytes are free in the ring. Only when all of it is in use does it wait for the GPU.
    fn take(self: *Uploads, gpu: *vk.Gpu, size: usize) !usize {
        var start = std.mem.alignForward(u64, self.filled, alignment);
        const until_end = ring_size - start % ring_size;
        if (size > until_end) start += until_end;

        while (start + size > self.emptied + ring_size) {
            const is_empty = self.emptied == self.filled;
            if (is_empty) {
                self.emptied = start;
                break;
            }
            if (self.given.front() == null) try gpu.uploadNow();
            const oldest = self.given.popFront().?;
            try gpu.waitFor(oldest.work);
            self.emptied = oldest.filled;
        }
        self.filled = start + size;
        return @intCast(start % ring_size);
    }

    /// Puts everything that waits at the beginning of a work.
    pub fn record(self: *Uploads, commands: c.VkCommandBuffer) void {
        for (self.copies.items) |*copy| vk.fill(commands, copy.to, copy.from, copy.regions[0..copy.count]);
        self.copies.clearRetainingCapacity();
    }

    pub fn wereGiven(self: *Uploads, gpu: *vk.Gpu, work: u64) !void {
        const known = if (self.given.back()) |newest| newest.filled else self.emptied;
        if (self.filled > known) try self.given.pushBack(gpu.gpa, .{ .filled = self.filled, .work = work });
    }
};
