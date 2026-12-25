const std = @import("std");
const bridge = @import("bridge");
const net = @import("network.zig");

/// The last snapshots, by tick, because each new one is sent as what changed since an older one.
pub const History = struct {
    size: usize = 0,
    layout: u64 = 0,
    bytes: []u8,
    ticks: [net.kept]u32 = @splat(0),

    pub fn init(gpa: std.mem.Allocator) !History {
        return .{ .bytes = try gpa.alloc(u8, net.kept * bridge.max_message) };
    }

    /// New code may change what is in a snapshot. Older ones are then useless, and the next is sent whole.
    pub fn follow(self: *History, shared: *const bridge.Shared) void {
        if (self.layout == shared.layout) return;
        self.* = .{ .bytes = self.bytes, .size = shared.kept_len, .layout = shared.layout };
    }

    pub fn forget(self: *History) void {
        self.ticks = @splat(0);
    }

    pub fn place(self: *History, tick: u32) []u8 {
        self.ticks[slotOf(tick)] = tick;
        return self.bytesOf(tick);
    }

    pub fn find(self: *History, tick: u32) ?[]u8 {
        const known = tick != 0 and self.ticks[slotOf(tick)] == tick;
        return if (known) self.bytesOf(tick) else null;
    }

    fn slotOf(tick: u32) usize {
        return tick / net.every % net.kept;
    }

    fn bytesOf(self: *History, tick: u32) []u8 {
        return self.bytes[slotOf(tick) * bridge.max_message ..][0..self.size];
    }
};
