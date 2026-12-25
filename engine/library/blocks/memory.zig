//! What the game makes on one of our threads must not lie in the memory that its own thread empties after every tick.
const std = @import("std");
const core = @import("core");
const Allocator = std.mem.Allocator;

/// Of the game's own thread.
var usual: Allocator = undefined;
threadlocal var arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
threadlocal var mine: ?Allocator = null;

/// From now on every thread that says `begin` has its own memory.
pub fn share() void {
    usual = core.memory.*;
    core.memory.* = .{ .ptr = undefined, .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free } };
}

pub fn begin() Allocator {
    mine = arena.allocator();
    return mine.?;
}

pub fn end() void {
    mine = null;
    _ = arena.reset(.retain_capacity);
}

fn here() Allocator {
    return mine orelse usual;
}

fn alloc(_: *anyopaque, length: usize, alignment: std.mem.Alignment, caller: usize) ?[*]u8 {
    return here().rawAlloc(length, alignment, caller);
}

fn resize(_: *anyopaque, memory: []u8, alignment: std.mem.Alignment, length: usize, caller: usize) bool {
    return here().rawResize(memory, alignment, length, caller);
}

fn remap(_: *anyopaque, memory: []u8, alignment: std.mem.Alignment, length: usize, caller: usize) ?[*]u8 {
    return here().rawRemap(memory, alignment, length, caller);
}

fn free(_: *anyopaque, memory: []u8, alignment: std.mem.Alignment, caller: usize) void {
    here().rawFree(memory, alignment, caller);
}
