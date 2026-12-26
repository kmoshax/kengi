//! The memory of the whole program. Outside of a release it knows at the end what nobody gave back.
const std = @import("std");
const builtin = @import("builtin");

pub const Memory = struct {
    watched: if (is_watched) std.heap.SafeAllocator else void = if (is_watched) .init(std.heap.page_allocator, .{}) else {},

    const is_watched = switch (builtin.mode) {
        .debug, .safe => true,
        .fast, .small => false,
    };

    pub fn allocator(self: *Memory) std.mem.Allocator {
        return if (is_watched) self.watched.allocator() else if (builtin.link_libc) std.heap.c_allocator else std.heap.smp_allocator;
    }

    /// Whether everything was given back. What was not is told with its size.
    pub fn end(self: *Memory) bool {
        return !is_watched or self.watched.deinit() == 0;
    }
};
