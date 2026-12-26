const std = @import("std");
const rows = @import("rows");
const difference = @import("difference.zig");
const depth = rows.Knowledge.depth;

/// The last worlds that the server has told of, by tick, because a row is sent as what has changed in it since an older one.
pub const History = struct {
    layout: u64 = 0,
    sorts: rows.Sorts = .{ .count = 0, .list = undefined },
    /// How many numbers a world has.
    size: usize = 0,
    worlds: []i64,
    ticks: [depth]u32 = @splat(0),
    /// The last one.
    tick: u32 = 0,
    /// When each row was changed the last time. 0 where nobody ever was.
    changed: []u32,
    /// In how many rows somebody is or was.
    row_count: u32 = 0,

    pub fn init(gpa: std.mem.Allocator) !History {
        return .{ .worlds = try gpa.alloc(i64, depth * rows.max_numbers), .changed = try gpa.alloc(u32, rows.max_rows) };
    }

    pub fn deinit(self: *History, gpa: std.mem.Allocator) void {
        gpa.free(self.worlds);
        gpa.free(self.changed);
    }

    /// After this nothing is known of what was before.
    pub fn begin(self: *History, layout: u64, sorts: *const rows.Sorts, size: usize) void {
        self.* = .{ .worlds = self.worlds, .changed = self.changed, .layout = layout, .sorts = sorts.*, .size = size };
        @memset(self.changed, 0);
    }

    pub fn add(self: *History, tick: u32, world: []const i64) void {
        self.row_count = difference.findChanged(self.changed, &self.sorts, tick, world, self.at(self.tick));
        @memcpy(self.placeOf(tick), world);
        self.ticks[tick / rows.every % depth] = tick;
        self.tick = tick;
    }

    pub fn at(self: *const History, tick: u32) ?[]const i64 {
        const is_known = tick != 0 and self.ticks[tick / rows.every % depth] == tick;
        return if (is_known) self.placeOf(tick) else null;
    }

    fn placeOf(self: *const History, tick: u32) []i64 {
        return self.worlds[tick / rows.every % depth * rows.max_numbers ..][0..self.size];
    }
};
