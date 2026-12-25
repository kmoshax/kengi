const std = @import("std");
const vk = @import("vulkan");
const Face = @import("blocks").layout.Face;

/// Pictures until the GPU has surely stopped reading something.
const rest = 3;
/// Rooms of similar sizes can take each other's place.
const smallest = 64;

/// Some faces, or as much of something else.
pub const Range = struct {
    first: u32 = 0,
    count: u32 = 0,

    fn end(self: Range) u32 {
        return self.first + self.count;
    }
};

/// Memory on the GPU for what comes and goes.
pub const Heap = struct {
    memory: vk.Buffer(Face),
    /// Sorted, and never two beside each other.
    free_ranges: std.ArrayList(Range),
    /// The GPU may still be reading these.
    resting: std.ArrayList(struct { range: Range, until: u64 }) = .empty,

    pub fn init(gpa: std.mem.Allocator, gpu: *vk.Gpu, size: u32) !Heap {
        var free_ranges: std.ArrayList(Range) = .empty;
        errdefer free_ranges.deinit(gpa);
        try free_ranges.append(gpa, .{ .count = size });
        return .{ .memory = try .init(gpu, size, .gpu), .free_ranges = free_ranges };
    }

    pub fn free(self: *Heap, gpa: std.mem.Allocator, gpu: *vk.Gpu) void {
        self.memory.free(gpu);
        self.free_ranges.deinit(gpa);
        self.resting.deinit(gpa);
    }

    /// Nothing when no place is large enough.
    pub fn take(self: *Heap, count: usize) ?Range {
        const needed: u32 = @intCast(std.mem.alignForward(usize, count, smallest));
        if (needed == 0) return .{};
        for (self.free_ranges.items, 0..) |*range, number| {
            if (range.count < needed) continue;
            const taken: Range = .{ .first = range.first, .count = needed };
            range.first += needed;
            range.count -= needed;
            if (range.count == 0) _ = self.free_ranges.orderedRemove(number);
            return taken;
        }
        return null;
    }

    /// All or nothing.
    pub fn takeAll(self: *Heap, gpa: std.mem.Allocator, counts: [4]usize, count: u64) !?[4]Range {
        var ranges: [4]Range = @splat(.{});
        for (counts, &ranges) |needed, *range| range.* = self.take(needed) orelse {
            for (ranges) |taken| try self.giveBack(gpa, taken, count);
            return null;
        };
        return ranges;
    }

    /// `count` is the number of the picture that is being made.
    pub fn giveBack(self: *Heap, gpa: std.mem.Allocator, range: Range, count: u64) !void {
        if (range.count == 0) return;
        try self.resting.append(gpa, .{ .range = range, .until = count + rest });
    }

    pub fn collect(self: *Heap, gpa: std.mem.Allocator, count: u64) !void {
        var i: usize = 0;
        while (i < self.resting.items.len) {
            if (self.resting.items[i].until >= count) {
                i += 1;
                continue;
            }
            try self.insert(gpa, self.resting.swapRemove(i).range);
        }
    }

    pub fn usedCount(self: *const Heap) usize {
        var count = self.memory.items.len;
        for (self.free_ranges.items) |range| count -= range.count;
        return count;
    }

    pub fn isTight(self: *const Heap) bool {
        return self.usedCount() > self.memory.items.len / 4 * 3;
    }

    fn insert(self: *Heap, gpa: std.mem.Allocator, range: Range) !void {
        const ranges = &self.free_ranges;
        const next = std.sort.lowerBound(Range, ranges.items, range, comparePlaces);
        const touches_before = next > 0 and ranges.items[next - 1].end() == range.first;
        const touches_next = next < ranges.items.len and range.end() == ranges.items[next].first;

        if (touches_before and touches_next) {
            ranges.items[next - 1].count += range.count + ranges.items[next].count;
            _ = ranges.orderedRemove(next);
        } else if (touches_before) {
            ranges.items[next - 1].count += range.count;
        } else if (touches_next) {
            ranges.items[next].first = range.first;
            ranges.items[next].count += range.count;
        } else try ranges.insert(gpa, next, range);
    }

    fn comparePlaces(wanted: Range, there: Range) std.math.Order {
        return std.math.order(wanted.first, there.first);
    }
};
