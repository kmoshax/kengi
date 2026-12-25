const std = @import("std");
const math = @import("math");
const blocks = @import("blocks");
const Key = blocks.Key;
const V3 = math.V3;

/// Seconds in which a part appears or disappears.
const change_time = 0.45;

/// Seconds that lie at least between two times that a part is made, for each level. Far away changes may show a little later, so that
/// many who dig do not keep everybody busy with parts that hardly change.
const rest_per_level = 0.5;

/// Where something lies in the memory on the GPU, counted in faces.
pub const Range = struct {
    first: u32 = 0,
    count: u32 = 0,

    pub fn end(self: Range) u32 {
        return self.first + self.count;
    }
};

/// A part of the land, as far as whoever draws it knows it.
pub const Node = struct {
    key: Key,
    /// Nothing until it was made for the first time.
    made: ?Made = null,
    lamps: []const V3 = &.{},

    /// It must have so many of the changes in the ledger.
    needs: u32 = 0,
    /// A thread makes it at this moment.
    is_busy: bool = false,
    /// When the eye began to wait for it.
    wished: ?f32 = null,
    /// Finer parts should be drawn instead of it.
    is_split: bool = false,

    /// The last picture in which somebody asked for it.
    asked: u64 = 0,
    /// It is drawn, and nothing else in its place. Parts that are about to go are drawn too.
    is_chosen: bool = false,
    /// From 0 to 1 while it appears, and back when it goes.
    amount: f32 = 0,
    /// Seconds that it still waits before it goes, while others appear in its place.
    waits: f32 = 0,

    /// What the GPU has of it.
    pub const Made = struct {
        solid: Range,
        solid_count: u32,
        clear: Range,
        clear_count: u32,
        columns: Range,
        covers: Range,
        top: u32,

        changes: u32,
        version: u32,
        hash: u64,
        /// In seconds.
        time: f32,
    };

    pub fn isCurrent(self: *const Node, version: u32) bool {
        const made = self.made orelse return false;
        return made.version == version and made.changes >= self.needs;
    }

    /// Whether it should be made, for the first time or again.
    pub fn isDue(self: *const Node, version: u32, now: f32) bool {
        if (self.isCurrent(version)) return false;
        const made = self.made orelse return true;
        const rest = rest_per_level * @as(f32, @floatFromInt(self.key.level));
        return made.version != version or now - made.time >= rest;
    }

    /// The old one goes only when the new ones are there, so nobody ever sees through the land.
    pub fn dissolve(self: *Node, seconds: f32) void {
        if (self.is_chosen) {
            self.waits = change_time;
            self.amount = @min(1, self.amount + seconds / change_time);
        } else if (self.waits > 0) {
            self.waits -= seconds;
        } else self.amount = @max(0, self.amount - seconds / change_time);
    }

    pub fn middle(self: *const Node) V3 {
        const x, const z = self.key.corner();
        const half = @as(f32, @floatFromInt(self.key.size())) * 0.5;
        return .{ @as(f32, @floatFromInt(x)) + half, self.halfHeight(), @as(f32, @floatFromInt(z)) + half };
    }

    /// Of a ball around everything in it.
    pub fn radius(self: *const Node) f32 {
        const half = @as(f32, @floatFromInt(self.key.size())) * 0.5;
        return math.length(V3{ half, self.halfHeight(), half });
    }

    fn halfHeight(self: *const Node) f32 {
        return @as(f32, @floatFromInt(if (self.made) |made| made.top else 0)) * 0.5;
    }
};
