//! The game's own memory: a pool for each kind of entity, and the events sent this tick.
const std = @import("std");
const kit = @import("kit");

pub const max_events = 4096;
/// The most that one event may carry.
pub const event_bytes = 64;

pub const Event = extern struct {
    data: [event_bytes]u8 align(16),
    kind: u16,
    to_kind: u16,
    slot: u16,
    version: u16,
};

/// Every pool, one after the other, at places fixed when the game is compiled.
pub fn World(comptime g: type) type {
    return struct {
        const Self = @This();
        events: kit.Queue(Event, max_events),

        /// Where the pools begin, and how large everything is.
        pub const start = std.mem.alignForward(usize, @sizeOf(kit.Queue(Event, max_events)), 64);
        pub const size = offsetOf(g.entities.len);

        pub fn PoolOf(comptime i: usize) type {
            return kit.Pool(g.entities[i], g.entities[i].capacity);
        }
        pub fn offsetOf(comptime n: usize) usize {
            comptime {
                var at = start;
                for (0..n) |i| at = std.mem.alignForward(usize, at + @sizeOf(PoolOf(i)), 64);
                return at;
            }
        }
        pub fn pool(self: *Self, comptime T: type) *kit.Pool(T, T.capacity) {
            const bytes: [*]align(64) u8 = @ptrCast(@alignCast(self));
            return @ptrCast(@alignCast(bytes + comptime offsetOf(indexOf(g.entities, T))));
        }
    };
}

pub fn indexOf(comptime list: anytype, comptime T: type) u16 {
    inline for (list, 0..) |Item, i| if (Item == T) return i;
    @compileError(@typeName(T) ++ " is not listed in game.zig");
}

/// The name of a type without the file it is in.
pub fn shortName(comptime T: type) []const u8 {
    const full = @typeName(T);
    return full[if (std.mem.lastIndexOfScalar(u8, full, '.')) |i| i + 1 else 0..];
}

/// Fields that are never sent.
pub fn isLocal(comptime T: type, comptime name: []const u8) bool {
    return listed(T, "local_fields", name);
}
/// Whether the game compiler put a field on one of the lists of its entity.
pub fn listed(comptime T: type, comptime list: []const u8, comptime name: []const u8) bool {
    if (@hasDecl(T, list)) for (@field(T, list)) |n| if (std.mem.eql(u8, n, name)) return true;
    return false;
}
