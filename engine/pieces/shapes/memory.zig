const std = @import("std");
const layout = @import("shapes").layout;
const Shown = @import("shapes").Shown;

/// Knows where each shape was in the last picture.
pub const Memory = struct {
    before: Poses = .empty,
    now: Poses = .empty,
    /// How many of one shape somebody has drawn in this picture.
    counts: std.AutoHashMapUnmanaged(Drawn, u32) = .empty,

    const Drawn = struct { painter: u32, shape: u32 };
    /// Whoever draws several of one shape draws them in the same order every time.
    const Key = struct { drawn: Drawn, turn: u32 };
    const Poses = std.AutoHashMapUnmanaged(Key, layout.Pose);

    pub fn free(self: *Memory, gpa: std.mem.Allocator) void {
        self.before.deinit(gpa);
        self.now.deinit(gpa);
        self.counts.deinit(gpa);
    }

    pub fn beginPicture(self: *Memory) void {
        std.mem.swap(Poses, &self.before, &self.now);
        self.now.clearRetainingCapacity();
        self.counts.clearRetainingCapacity();
    }

    /// What was not there before has not moved.
    pub fn follow(self: *Memory, gpa: std.mem.Allocator, shown: Shown, pose: layout.Pose) !layout.Placed {
        const drawn: Drawn = .{ .painter = shown.painter, .shape = shown.shape };
        const count = try self.counts.getOrPutValue(gpa, drawn, 0);
        const key: Key = .{ .drawn = drawn, .turn = count.value_ptr.* };
        count.value_ptr.* += 1;
        try self.now.put(gpa, key, pose);
        return .{ .now = pose, .before = self.before.get(key) orelse pose, .is_in_front = @intFromBool(shown.is_in_front), .dye = shown.dye };
    }
};
