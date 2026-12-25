//! What `kengi check` says about the land: how much of it there is, and how long the eye had to wait for it.
const std = @import("std");
const blocks = @import("blocks");
const Heap = @import("heap.zig").Heap;
const Nodes = @import("block_choice").Nodes;
const Watch = @import("watch").Watch;

/// Counts real time, because threads need just as long when the time of the match stands still.
pub const Report = struct {
    io: std.Io,
    /// Nanoseconds at the first picture, and seconds since then.
    began: ?i96 = null,
    now: f32 = 0,
    /// The most seconds that the land kept one picture waiting.
    longest_work: f32 = 0,
    /// When everything up to the horizon was there for the first time.
    complete: ?f32 = null,

    /// How long parts took from when they were needed until they could be seen, since then.
    waits: u32 = 0,
    all_waits: f32 = 0,
    longest_wait: f32 = 0,

    pub fn beginPicture(self: *Report) void {
        if (self.began == null) self.began = self.clock();
        self.now = self.time();
    }

    pub fn endPicture(self: *Report) void {
        if (self.complete != null) self.longest_work = @max(self.longest_work, self.time() - self.now);
    }

    fn time(self: *const Report) f32 {
        return @as(f32, @floatFromInt(self.clock() - self.began.?)) / std.time.ns_per_s;
    }

    fn clock(self: *const Report) i96 {
        return std.Io.Clock.awake.now(self.io).nanoseconds;
    }

    pub fn came(self: *Report, wished: f32) void {
        if (self.complete == null) return;
        const wait = self.now - wished;
        self.waits += 1;
        self.all_waits += wait;
        self.longest_wait = @max(self.longest_wait, wait);
    }

    pub fn write(self: *Report, watch: *Watch, nodes: *const Nodes, heap: *const Heap, is_complete: bool) void {
        if (is_complete and self.complete == null) self.complete = self.now;

        var faces: u64 = 0;
        var parts: u32 = 0;
        var all = nodes.valueIterator();
        while (all.next()) |node| {
            const made = node.*.made orelse continue;
            faces += made.solid_count + made.clear_count;
            parts += 1;
        }
        watch.note("land", "{d} parts, {d:.2} million faces, {d:.0} of {d:.0} MB on the GPU, everything there after {?d:.1} s", .{
            parts, @as(f32, @floatFromInt(faces)) / 1e6, megabytes(heap.usedCount()), megabytes(heap.memory.items.len), self.complete,
        });
        const average = self.all_waits / @as(f32, @floatFromInt(@max(1, self.waits)));
        watch.note("land since then", "{d} parts came, {d:.2} s after they were needed and {d:.2} s at worst, with {d:.1} ms of work for a picture at worst", .{
            self.waits, average, self.longest_wait, self.longest_work * 1000,
        });
    }

    fn megabytes(count: usize) f32 {
        return @as(f32, @floatFromInt(count * @sizeOf(blocks.layout.Face))) / 1e6;
    }
};
