const std = @import("std");
const layout = @import("shapes").layout;
const Shown = @import("shapes").Shown;

/// Knows where each shape was in the last picture.
pub const Memory = struct {
    before: Poses = .empty,
    now: Poses = .empty,

    const Poses = std.AutoHashMapUnmanaged(Key, layout.Pose);
    /// Whoever draws several of one shape draws them in the same order every time.
    const Key = struct { painter: u32, shape: u32, turn: u32 };

    pub fn free(self: *Memory, gpa: std.mem.Allocator) void {
        self.before.deinit(gpa);
        self.now.deinit(gpa);
    }

    pub fn beginPicture(self: *Memory) void {
        std.mem.swap(Poses, &self.before, &self.now);
        self.now.clearRetainingCapacity();
    }

    /// What was not there before has not moved.
    pub fn follow(self: *Memory, gpa: std.mem.Allocator, shown: Shown, pose: layout.Pose) !layout.Placed {
        var key: Key = .{ .painter = shown.painter, .shape = shown.shape, .turn = 0 };
        while (self.now.contains(key)) key.turn += 1;
        try self.now.put(gpa, key, pose);
        return .{ .now = pose, .before = self.before.get(key) orelse pose, .is_in_front = @intFromBool(shown.is_in_front), .dye = shown.dye };
    }
};
