//! The parts that the game program has at hand, for whoever walks there and for whoever draws them.
const std = @import("std");
const Key = @import("parts.zig").Key;
const Part = @import("parts.zig").Part;

/// Each key may lie in one of eight places. The one that nobody asked for the longest makes room.
const ways = 8;
const sets = 128;
pub const places = ways * sets;

pub const Store = extern struct {
    keys: [places]Key,
    /// So many of the changes in the ledger are in each part.
    changes: [places]u32,
    /// When somebody last asked for it.
    used: [places]u32,
    now: u32,
    parts: [places]Part,

    pub fn clear(self: *Store) void {
        @memset(&self.keys, .none);
        @memset(&self.used, 0);
        self.now = 1;
    }

    pub fn find(self: *const Store, key: Key) ?usize {
        const first = firstPlace(key);
        const wanted: @Vector(ways, u64) = @splat(@bitCast(key));
        const there: @Vector(ways, u64) = @bitCast(self.keys[first..][0..ways].*);
        const which = std.simd.firstTrue(there == wanted) orelse return null;
        return first + which;
    }

    /// Room for a part, where another one may have been.
    pub fn place(self: *Store, key: Key) usize {
        const at = self.find(key) orelse self.leastUsed(firstPlace(key));
        self.keys[at] = key;
        return at;
    }

    fn leastUsed(self: *const Store, first: usize) usize {
        var best = first;
        for (first..first + ways) |at| {
            if (self.keys[at] == Key.none) return at;
            if (self.used[at] < self.used[best]) best = at;
        }
        return best;
    }
};

/// Parts that lie beside each other never share their eight places.
fn firstPlace(key: Key) usize {
    const x: u32 = @bitCast(@as(i32, key.x));
    const z: u32 = @bitCast(@as(i32, key.z));
    return (x +% z *% 11 +% @as(u32, key.level) *% 37) % sets * ways;
}
