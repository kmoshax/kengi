//! Turns the world into a message for other computers, and back.
//!
//! Every place has a fixed position in the message, and empty places are zero. Two messages in a row are then nearly
//! equal, and the engine sends only the bytes that differ.
const std = @import("std");
const Shared = @import("bridge").Shared;
const worlds = @import("world.zig");

/// Before each entity: whether it is alive, and its version.
const Head = extern struct {
    alive: u8,
    version: [2]u8,
};

pub fn Snapshot(comptime game: type) type {
    return struct {
        const World = worlds.World(game);

        pub const size = total: {
            var sum: usize = 0;
            for (game.entities) |T| sum += (@sizeOf(Head) + sentSize(T)) * T.capacity;
            break :total sum;
        };

        pub fn save(shared: *Shared, world: *World) void {
            var rest: []u8 = shared.message[0..size];
            inline for (game.entities) |T| {
                const pool = world.pool(T);
                for (pool.alive, pool.version, &pool.items) |alive, version, *item| {
                    const head: Head = .{ .alive = @intFromBool(alive), .version = @bitCast(version) };
                    @memcpy(take(&rest, @sizeOf(Head)), std.mem.asBytes(&head));
                    inline for (comptime sentFields(T)) |name| {
                        const bytes = std.mem.asBytes(&@field(item, name));
                        const out = take(&rest, bytes.len);
                        if (alive) @memcpy(out, bytes) else @memset(out, 0);
                    }
                }
            }
            shared.message_len = size;
        }

        /// The engine only passes on messages from a server with the same `layout`, but bytes from a network are
        /// never trusted: a value that is not possible for its type leaves the field as it was.
        pub fn load(shared: *Shared, world: *World) void {
            if (shared.message_len != size) return;
            var rest: []u8 = shared.message[0..size];
            inline for (game.entities) |T| {
                const pool = world.pool(T);
                for (&pool.alive, &pool.version, &pool.items) |*alive, *version, *item| {
                    const head = std.mem.bytesToValue(Head, take(&rest, @sizeOf(Head)));
                    const now_alive = head.alive == 1;
                    const now_version: u16 = @bitCast(head.version);
                    const is_the_same = alive.* and version.* == now_version;
                    if (now_alive and !is_the_same) item.* = .{};
                    alive.* = now_alive;
                    version.* = now_version;

                    inline for (comptime sentFields(T)) |name| {
                        const field = &@field(item, name);
                        const bytes = take(&rest, @sizeOf(@TypeOf(field.*)));
                        if (now_alive and isPossible(@TypeOf(field.*), bytes)) @memcpy(std.mem.asBytes(field), bytes);
                    }
                }
            }
        }
    };
}

fn take(rest: *[]u8, comptime amount: usize) *[amount]u8 {
    defer rest.* = rest.*[amount..];
    return rest.*[0..amount];
}

fn sentFields(comptime T: type) []const []const u8 {
    var names: []const []const u8 = &.{};
    for (@typeInfo(T).@"struct".field_names) |name| {
        if (!worlds.isLocal(T, name)) names = names ++ &[_][]const u8{name};
    }
    return names;
}

fn sentSize(comptime T: type) usize {
    var sum: usize = 0;
    for (sentFields(T)) |name| sum += @sizeOf(@FieldType(T, name));
    return sum;
}

/// Whether these bytes are a value that `T` can have.
fn isPossible(comptime T: type, bytes: *const [@sizeOf(T)]u8) bool {
    switch (@typeInfo(T)) {
        .bool => return bytes[0] <= 1,
        .@"enum" => |info| {
            const number = std.mem.bytesToValue(info.tag_type, bytes);
            inline for (info.field_names) |name| if (number == @backingInt(@field(T, name))) return true;
            return false;
        },
        .float => return std.math.isFinite(std.mem.bytesToValue(T, bytes)),
        .array => |info| {
            const item_size = @sizeOf(info.child);
            for (0..info.len) |i| if (!isPossible(info.child, bytes[i * item_size ..][0..item_size])) return false;
            return true;
        },
        .@"struct" => |info| {
            inline for (info.field_names, info.field_types) |name, Field| {
                if (!isPossible(Field, bytes[@offsetOf(T, name)..][0..@sizeOf(Field)])) return false;
            }
            return true;
        },
        else => return true,
    }
}
