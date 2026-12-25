const std = @import("std");
const At = @import("shaders").At;
const vk = @import("vulkan");

/// Hands out parts of a buffer, one after the other.
pub const Room = struct {
    buffer: vk.Buffer(u8),
    used: usize = 0,

    pub fn List(comptime T: type) type {
        return struct { items: []T, address: At(T) };
    }

    /// Nothing when it is full.
    pub fn take(self: *Room, comptime T: type, count: usize) ?List(T) {
        const start = std.mem.alignForward(usize, self.used, 16);
        const end = start + count * @sizeOf(T);
        if (end > self.buffer.items.len) return null;
        self.used = end;
        return .{
            .items = @ptrCast(@alignCast(self.buffer.items[start..end])),
            .address = self.buffer.address.plus(start).as(T),
        };
    }
};
