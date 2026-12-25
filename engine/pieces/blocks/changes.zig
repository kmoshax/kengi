//! What was built and dug, as the ledger has it, put into parts of the land.
const std = @import("std");
const parts = @import("parts.zig");
const Key = parts.Key;

/// Where a block is, in the 56 bits that the ledger has for it.
pub const Spot = packed struct(u56) {
    x: i24,
    z: i24,
    y: u8,
};

/// Metres from the middle of the world to where it ends, because a `Spot` has no more bits.
pub const furthest = 1 << 23;

/// What changed in one part, sorted by column.
pub const Changed = struct {
    list: []Entry = &.{},

    const Entry = struct {
        column: u16,
        y: u8,
        kind: u8,
        /// Which block of a far column it is. Only the last change of each counts.
        block: u56,
        order: u32,

        fn comesFirst(_: void, a: Entry, b: Entry) bool {
            if (a.column != b.column) return a.column < b.column;
            if (a.y != b.y) return a.y < b.y;
            if (a.block != b.block) return a.block < b.block;
            return a.order < b.order;
        }
    };

    /// `changes` are those of the ledger.
    pub fn find(gpa: std.mem.Allocator, key: Key, changes: anytype) !Changed {
        const low_x, const low_z = key.corner();
        var found: std.ArrayList(Entry) = .empty;
        for (changes, 0..) |change, order| {
            const spot: Spot = @bitCast(change.at);
            const x = ((spot.x - low_x) >> @intCast(key.level)) + 1;
            const z = ((spot.z - low_z) >> @intCast(key.level)) + 1;
            if (x < 0 or z < 0 or x >= parts.with_edge or z >= parts.with_edge) continue;
            try found.append(gpa, .{
                .column = @intCast(x + parts.with_edge * z),
                .y = spot.y,
                .kind = change.now,
                .block = change.at,
                .order = @intCast(order),
            });
        }
        std.sort.pdq(Entry, found.items, {}, Entry.comesFirst);
        return .{ .list = found.items };
    }

    /// Changes one column. `area` is how many real columns it stands for. What was built shows as soon as it is a quarter of the
    /// column wide and deep, what was dug only where at least half of a layer is gone. Nothing was built from the height that it returns
    /// on.
    pub fn put(self: *Changed, column: usize, area: u64, blocks: []u8) usize {
        var top: usize = 0;
        while (self.list.len > 0 and self.list[0].column == column) {
            const y = self.list[0].y;
            var built: ?u8 = null;
            var there: u64 = 0;
            var gone: u64 = 0;
            while (self.list.len > 0 and self.list[0].column == column and self.list[0].y == y) {
                const entry = self.list[0];
                self.list = self.list[1..];
                const is_replaced = self.list.len > 0 and self.list[0].block == entry.block;
                if (is_replaced) continue;
                if (entry.kind == 0) {
                    gone += 1;
                } else {
                    there += 1;
                    built = entry.kind;
                }
            }
            if (there * 16 >= area) {
                blocks[y] = built.?;
                top = @as(usize, y) + 1;
            } else if (gone * 2 >= area) blocks[y] = 0;
        }
        return top;
    }
};
