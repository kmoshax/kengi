//! Where every field of the world is, so that new code can take over a world that older code made.
const std = @import("std");
const bridge = @import("bridge");
const worlds = @import("world.zig");
const Field = bridge.Field;
const Shared = bridge.Shared;
const shortName = worlds.shortName;

pub fn Layout(comptime game: type) type {
    return struct {
        const World = worlds.World(game);

        const all_fields = fields: {
            @setEvalBranchQuota(200_000);
            var list: []const Field = &.{};
            for (game.entities, 0..) |T, i| {
                const Pool = World.PoolOf(i);
                const start = World.offsetOf(i);
                const items = start + @offsetOf(Pool, "items");
                list = list ++ &[_]Field{
                    fieldOf(T, "(version)", u16, start + @offsetOf(Pool, "version"), @sizeOf(u16)),
                    fieldOf(T, "(alive)", bool, start + @offsetOf(Pool, "alive"), @sizeOf(bool)),
                };
                const info = @typeInfo(T).@"struct";
                for (info.field_names, info.field_types) |name, Value| {
                    list = list ++ &[_]Field{fieldOf(T, name, Value, items + @offsetOf(T, name), @sizeOf(T))};
                }
            }
            if (list.len > bridge.max_fields) @compileError("too many fields");
            break :fields list[0..list.len].*;
        };

        /// The same for every build that sends the same fields. Computers with different numbers cannot play together.
        const number: u64 = hash: {
            @setEvalBranchQuota(2_000_000);
            var hash = std.hash.Fnv1a_64.init();
            for (game.entities) |T| {
                hash.update(shortName(T) ++ std.fmt.comptimePrint("{d}", .{T.capacity}));
                const info = @typeInfo(T).@"struct";
                for (info.field_names, info.field_types) |name, Value| {
                    if (!worlds.isLocal(T, name)) hash.update(name ++ ":" ++ describe(Value) ++ ";");
                }
            }
            break :hash hash.final();
        };

        pub fn write(shared: *Shared) void {
            @memcpy(shared.fields[0..all_fields.len], &all_fields);
            shared.field_count = all_fields.len;
            shared.layout = number;
        }

        pub fn same(shared: *const Shared) bool {
            if (shared.field_count != all_fields.len) return false;
            return std.mem.eql(u8, std.mem.sliceAsBytes(shared.fields[0..all_fields.len]), std.mem.sliceAsBytes(&all_fields));
        }

        /// Moves a world made by an older build into this build's layout. Fields are matched by entity, name and
        /// type. New fields get their start value, and fields that are gone are forgotten.
        /// False when the old world cannot be read. Nothing has been touched then.
        pub fn adopt(shared: *Shared) bool {
            // The box list is rebuilt anyway, so it can hold the old world meanwhile.
            const old_world = std.mem.sliceAsBytes(&shared.boxes);
            const all_old_fields = shared.fields;
            const old_fields = all_old_fields[0..@min(shared.field_count, bridge.max_fields)];
            const used = endOf(old_fields);
            if (used > old_world.len or used > shared.world.len) return false;

            @memcpy(old_world[0..used], shared.world[0..used]);
            fillWithStartValues(shared);
            for (all_fields) |to| for (old_fields) |from| {
                if (!isSameField(to, from)) continue;
                for (0..@min(to.count, from.count)) |i| {
                    const old_value = old_world[from.offset + i * from.stride ..][0..to.size];
                    @memcpy(shared.world[to.offset + i * to.stride ..][0..to.size], old_value);
                }
            };
            return true;
        }

        fn fillWithStartValues(shared: *Shared) void {
            @memset(shared.world[0..World.size], 0);
            const world: *World = @ptrCast(@alignCast(&shared.world));
            inline for (game.entities) |T| {
                for (&world.pool(T).items) |*item| item.* = .{};
            }
        }
    };
}

fn endOf(fields: []const Field) usize {
    var end: usize = 0;
    for (fields) |field| {
        if (field.count > 0) end = @max(end, field.offset + field.stride * (field.count - 1) + field.size);
    }
    return end;
}

fn isSameField(a: Field, b: Field) bool {
    return std.mem.eql(u8, &a.entity, &b.entity) and std.mem.eql(u8, &a.name, &b.name) and std.mem.eql(u8, &a.type, &b.type);
}

fn fieldOf(comptime T: type, comptime name: []const u8, comptime Value: type, offset: usize, stride: usize) Field {
    return .{
        .entity = text(32, shortName(T)),
        .name = text(32, name),
        .type = text(64, describe(Value)),
        .offset = offset,
        .size = @sizeOf(Value),
        .stride = stride,
        .count = T.capacity,
    };
}

/// Text that is too long becomes a number made from all of it, which still tells different ones apart.
fn text(comptime size: usize, comptime from: []const u8) [size]u8 {
    const kept = if (from.len <= size) from else std.fmt.comptimePrint("#{x}", .{std.hash.Fnv1a_64.hash(from)});
    var out: [size]u8 = @splat(0);
    @memcpy(out[0..kept.len], kept);
    return out;
}

/// The type and what is inside it, so that adding a value to an enum counts as a change.
fn describe(comptime T: type) []const u8 {
    switch (@typeInfo(T)) {
        .@"enum" => |info| {
            var out: []const u8 = "enum";
            for (info.field_names) |name| out = out ++ " " ++ name;
            return out;
        },
        .array => |info| return std.fmt.comptimePrint("[{d}]", .{info.len}) ++ describe(info.child),
        .@"struct" => |info| {
            var out: []const u8 = @typeName(T) ++ "{";
            for (info.field_names, info.field_types) |name, Value| out = out ++ name ++ ":" ++ describe(Value) ++ ";";
            return out ++ "}";
        },
        else => return @typeName(T),
    }
}
