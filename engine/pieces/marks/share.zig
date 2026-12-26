const std = @import("std");
const Mark = @import("layout.zig").Mark;

const most = 256;

/// The marks of a match, in the memory that the game shares with the engine.
pub const Share = extern struct {
    /// Whether this game ever leaves any.
    is_wanted: bool,
    /// How many were left since the match began. The newest take the places of the oldest.
    count: u32,
    list: [most]Mark,

    /// They stay from one picture to the next.
    pub fn clear(_: *Share) void {}

    pub fn left(self: *const Share) []const Mark {
        return self.list[0..@min(self.count, most)];
    }

    pub fn has(self: *const Share, place: [3]f32) bool {
        for (self.left()) |mark| if (std.mem.eql(f32, &mark.at, &place)) return true;
        return false;
    }

    pub fn add(self: *Share, mark: Mark) void {
        self.list[self.count % most] = mark;
        self.count += 1;
    }
};
