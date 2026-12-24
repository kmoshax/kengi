//! Remembers snapshots, because each new one is sent as what changed since an older one.
const std = @import("std");
const memory = @import("shared").memory;
const net = @import("net.zig");

/// The last snapshots, by tick.
pub const History = struct {
    size: usize = 0,
    layout: u64 = 0,
    bytes: []u8,
    ticks: [net.kept]u32 = @splat(0),
    pub fn init(gpa: std.mem.Allocator) !History {
        return .{ .bytes = try gpa.alloc(u8, net.kept * memory.max_message) };
    }
    /// New code may change what is in a snapshot. Older ones are then useless, and the next is sent whole.
    /// Call it after `save`.
    pub fn follow(r: *History, s: *const memory.Shared) void {
        if (r.layout == s.layout) return;
        r.* = .{ .bytes = r.bytes, .size = s.message_len, .layout = s.layout };
    }
    pub fn place(r: *History, tick: u32) []u8 {
        const i = tick / net.every % net.kept;
        r.ticks[i] = tick;
        return r.bytes[i * memory.max_message ..][0..r.size];
    }
    pub fn find(r: *History, tick: u32) ?[]u8 {
        const i = tick / net.every % net.kept;
        if (tick == 0 or r.ticks[i] != tick) return null;
        return r.bytes[i * memory.max_message ..][0..r.size];
    }
};
