//! Turns the world into a message for other computers, and back.
//!
//! Every place has a fixed position in the message, and empty places are zero. Two messages in a row are then nearly
//! equal, and the engine sends only the bytes that differ.
const std = @import("std");
const Shared = @import("shared").Shared;
const World = @import("world.zig").World;
const isLocal = @import("world.zig").isLocal;

pub fn Snapshot(comptime g: type) type {
    return struct {
        const W = World(g);

        pub const size = blk: {
            var n: usize = 0;
            for (g.entities) |T| n += (sentSize(T) + 3) * T.capacity;
            break :blk n;
        };
        fn sentSize(comptime T: type) usize {
            var n: usize = 0;
            const info = @typeInfo(T).@"struct";
            for (info.field_names, info.field_types) |name, F| if (!isLocal(T, name)) {
                n += @sizeOf(F);
            };
            return n;
        }
        pub fn save(s: *Shared, w: *W) void {
            var at: usize = 0;
            inline for (g.entities) |T| {
                const pool = w.pool(T);
                const info = @typeInfo(T).@"struct";
                for (0..T.capacity) |i| {
                    s.message[at] = @intFromBool(pool.alive[i]);
                    @memcpy(s.message[at + 1 ..][0..2], std.mem.asBytes(&pool.version[i]));
                    at += 3;
                    if (!pool.alive[i]) @memset(s.message[at..][0..comptime sentSize(T)], 0);
                    inline for (info.field_names, info.field_types) |name, F| if (comptime !isLocal(T, name)) {
                        if (pool.alive[i]) @memcpy(s.message[at..][0..@sizeOf(F)], std.mem.asBytes(&@field(pool.items[i], name)));
                        at += @sizeOf(F);
                    };
                }
            }
            s.message_len = @intCast(at);
        }
        /// The engine only passes on messages from a server with the same `layout`, but bytes from a network are
        /// never trusted: a value that is not possible for its type leaves the field as it was.
        pub fn load(s: *Shared, into: *W) void {
            if (s.message_len != size) return;
            var at: usize = 0;
            inline for (g.entities) |T| {
                const pool = into.pool(T);
                const info = @typeInfo(T).@"struct";
                for (0..T.capacity) |i| {
                    const version = std.mem.bytesToValue(u16, s.message[at + 1 ..][0..2]);
                    const alive = s.message[at] == 1;
                    if (alive and !(pool.alive[i] and pool.version[i] == version)) pool.items[i] = .{};
                    pool.alive[i] = alive;
                    pool.version[i] = version;
                    at += 3;
                    inline for (info.field_names, info.field_types) |name, F| if (comptime !isLocal(T, name)) {
                        if (alive) take(F, &@field(pool.items[i], name), s.message[at..][0..@sizeOf(F)]);
                        at += @sizeOf(F);
                    };
                }
            }
        }
        fn take(comptime F: type, to: *F, bytes: *const [@sizeOf(F)]u8) void {
            if (possible(F, bytes)) @memcpy(std.mem.asBytes(to), bytes);
        }
    };
}

/// Whether these bytes are a value that `F` can have.
fn possible(comptime F: type, bytes: *const [@sizeOf(F)]u8) bool {
    switch (@typeInfo(F)) {
        .bool => return bytes[0] <= 1,
        .@"enum" => |e| {
            const n = std.mem.bytesToValue(e.tag_type, bytes);
            inline for (e.field_names) |name| if (n == @backingInt(@field(F, name))) return true;
            return false;
        },
        .float => return std.math.isFinite(std.mem.bytesToValue(F, bytes)),
        .array => |a| {
            for (0..a.len) |i| if (!possible(a.child, bytes[i * @sizeOf(a.child) ..][0..@sizeOf(a.child)])) return false;
            return true;
        },
        .@"struct" => |st| {
            inline for (st.field_names, st.field_types) |name, T| if (!possible(T, bytes[@offsetOf(F, name)..][0..@sizeOf(T)])) return false;
            return true;
        },
        else => return true,
    }
}
