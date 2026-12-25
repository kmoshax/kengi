//! No program, however strange, may take all the memory of the computer: neither while kaf works on it nor while it runs.
const std = @import("std");
const builtin = @import("builtin");
const Alignment = std.mem.Alignment;

const gigabyte = 1 << 30;
const most_for_kaf = 2 * gigabyte;
const most_for_others = 4 * gigabyte;

const pages = std.heap.page_allocator;
var used: std.atomic.Value(usize) = .init(0);

/// All memory of kaf comes from here.
pub const allocator: std.mem.Allocator = .{
    .ptr = undefined,
    .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free },
};

/// For Zig and the finished program, each for itself. Only Linux can do this.
pub fn limitWhatIsStarted() void {
    if (builtin.os.tag != .linux) return;
    var limits = std.posix.getrlimit(.DATA) catch return;
    limits.cur = @min(limits.cur, most_for_others);
    std.posix.setrlimit(.DATA, limits) catch return;
}

fn alloc(_: *anyopaque, count: usize, alignment: Alignment, caller: usize) ?[*]u8 {
    use(count);
    return pages.rawAlloc(count, alignment, caller);
}

fn resize(_: *anyopaque, old: []u8, alignment: Alignment, count: usize, caller: usize) bool {
    const is_done = pages.rawResize(old, alignment, count, caller);
    if (is_done) useInstead(old.len, count);
    return is_done;
}

fn remap(_: *anyopaque, old: []u8, alignment: Alignment, count: usize, caller: usize) ?[*]u8 {
    const place = pages.rawRemap(old, alignment, count, caller) orelse return null;
    useInstead(old.len, count);
    return place;
}

fn free(_: *anyopaque, old: []u8, alignment: Alignment, caller: usize) void {
    pages.rawFree(old, alignment, caller);
    _ = used.fetchSub(old.len, .monotonic);
}

fn useInstead(before: usize, after: usize) void {
    _ = used.fetchSub(before, .monotonic);
    use(after);
}

/// Ends kaf at once, because nobody who asks for memory could do anything better.
fn use(count: usize) void {
    if (used.fetchAdd(count, .monotonic) + count <= most_for_kaf) return;
    std.debug.print("kaf stopped, because it needs more than {d} GB of memory for this\n", .{most_for_kaf / gigabyte});
    std.process.exit(1);
}
