const std = @import("std");
const packet = @import("network").packet;

/// Puts a message together that did not fit into one packet.
pub const Assembly = struct {
    number: u32 = 0,
    has: [packet.max_parts]bool = @splat(false),
    received: usize = 0,
    size: usize = 0,
    bytes: []u8,

    pub fn init(gpa: std.mem.Allocator) !Assembly {
        return .{ .bytes = try gpa.alloc(u8, packet.max_parts * packet.room) };
    }

    pub fn free(self: *Assembly, gpa: std.mem.Allocator) void {
        gpa.free(self.bytes);
    }

    /// The whole message, once its last part has arrived. A newer one takes the place of one that is not complete.
    pub fn add(self: *Assembly, number: u32, part: usize, part_count: usize, data: []const u8) ?[]const u8 {
        const is_last = part + 1 == part_count;
        const right_size = data.len == packet.room or (is_last and data.len < packet.room);
        if (part >= part_count or !right_size) return null;
        if (part_count == 1) return data;

        if (number < self.number) return null;
        if (number > self.number) self.* = .{ .number = number, .bytes = self.bytes };
        if (self.has[part]) return null;

        @memcpy(self.bytes[part * packet.room ..][0..data.len], data);
        self.has[part] = true;
        self.received += 1;
        if (is_last) self.size = part * packet.room + data.len;
        return if (self.received == part_count) self.bytes[0..self.size] else null;
    }
};
