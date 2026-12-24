//! Where every field of the world is, so that new code can take over a world that older code made.
const std = @import("std");
const memory = @import("shared").memory;
const Shared = memory.Shared;
const World = @import("world.zig").World;
const isLocal = @import("world.zig").isLocal;
const shortName = @import("world.zig").shortName;

pub fn Layout(comptime g: type) type {
    return struct {
        const W = World(g);

        const all_fields = blk: {
            @setEvalBranchQuota(200_000);
            var list: []const memory.Field = &.{};
            for (g.entities, 0..) |T, ti| {
                const P = W.PoolOf(ti);
                const base = W.offsetOf(ti);
                list = list ++ &[_]memory.Field{
                    field(shortName(T), "(version)", "u16", base + @offsetOf(P, "version"), 2, 2, T.capacity),
                    field(shortName(T), "(alive)", "bool", base + @offsetOf(P, "alive"), 1, 1, T.capacity),
                };
                const info = @typeInfo(T).@"struct";
                for (info.field_names, info.field_types) |name, F| list = list ++ &[_]memory.Field{
                    field(shortName(T), name, describe(F), base + @offsetOf(P, "items") + @offsetOf(T, name), @sizeOf(F), @sizeOf(T), T.capacity),
                };
            }
            if (list.len > memory.max_fields) @compileError("too many fields");
            break :blk list[0..list.len].*;
        };
        fn field(
            comptime entity: []const u8,
            comptime name: []const u8,
            comptime kind: []const u8,
            offset: usize,
            size: usize,
            stride: usize,
            count: usize,
        ) memory.Field {
            return .{
                .entity = text(32, entity),
                .name = text(32, name),
                .type = text(64, kind),
                .offset = offset,
                .size = size,
                .stride = stride,
                .count = count,
            };
        }
        /// The same for every build that sends the same fields. Computers with different numbers cannot play together.
        pub const number: u64 = blk: {
            @setEvalBranchQuota(2_000_000);
            var h = std.hash.Fnv1a_64.init();
            for (g.entities) |T| {
                h.update(shortName(T) ++ std.fmt.comptimePrint("{d}", .{T.capacity}));
                const info = @typeInfo(T).@"struct";
                for (info.field_names, info.field_types) |name, F| if (!isLocal(T, name)) h.update(name ++ ":" ++ describe(F) ++ ";");
            }
            break :blk h.final();
        };

        pub fn write(s: *Shared) void {
            for (all_fields, 0..) |f, i| s.fields[i] = f;
            s.field_count = all_fields.len;
            s.layout = number;
        }
        pub fn same(s: *Shared) bool {
            if (s.field_count != all_fields.len) return false;
            for (all_fields, 0..) |f, i| if (!std.mem.eql(u8, std.mem.asBytes(&f), std.mem.asBytes(&s.fields[i]))) return false;
            return true;
        }
        /// Moves a world made by an older build into this build's layout. Fields are matched by entity, name and
        /// type. New fields get their start value, and fields that are gone are forgotten.
        /// False when the old world cannot be read. Nothing has been touched then.
        pub fn adopt(s: *Shared) bool {
            // The box list is rebuilt anyway, so it can hold the old world meanwhile.
            const spare = std.mem.sliceAsBytes(s.boxes[0..]);
            const old_fields = s.fields;
            const old_count = @min(s.field_count, memory.max_fields);
            var used: usize = 0;
            for (old_fields[0..old_count]) |f| if (f.count > 0) {
                used = @max(used, f.offset + f.stride * (f.count - 1) + f.size);
            };
            if (used > spare.len or used > s.world.len) return false;
            @memcpy(spare[0..used], s.world[0..used]);
            @memset(s.world[0..W.size], 0);
            const w: *W = @ptrCast(@alignCast(&s.world));
            inline for (g.entities) |T| for (&w.pool(T).items) |*it| {
                it.* = .{};
            };
            for (all_fields) |to| for (old_fields[0..old_count]) |from| {
                if (!std.mem.eql(u8, &to.entity, &from.entity) or !std.mem.eql(u8, &to.name, &from.name) or !std.mem.eql(u8, &to.type, &from.type)) continue;
                for (0..@min(to.count, from.count)) |i| {
                    @memcpy(s.world[to.offset + i * to.stride ..][0..to.size], spare[from.offset + i * from.stride ..][0..to.size]);
                }
            };
            return true;
        }
    };
}

fn text(comptime n: usize, comptime from: []const u8) [n]u8 {
    var out: [n]u8 = @splat(0);
    if (from.len <= n) {
        @memcpy(out[0..from.len], from);
    } else {
        // Too long to keep: a number made from the whole text still tells different ones apart.
        const h = std.fmt.comptimePrint("#{x}", .{std.hash.Fnv1a_64.hash(from)});
        @memcpy(out[0..h.len], h);
    }
    return out;
}
/// The type and what is inside it, so that adding a value to an enum counts as a change.
fn describe(comptime F: type) []const u8 {
    return switch (@typeInfo(F)) {
        .@"enum" => |e| blk: {
            var out: []const u8 = "enum";
            for (e.field_names) |n| out = out ++ " " ++ n;
            break :blk out;
        },
        .array => |a| std.fmt.comptimePrint("[{d}]", .{a.len}) ++ describe(a.child),
        .@"struct" => |st| blk: {
            var out: []const u8 = @typeName(F) ++ "{";
            for (st.field_names, st.field_types) |n, T| out = out ++ n ++ ":" ++ describe(T) ++ ";";
            break :blk out ++ "}";
        },
        else => @typeName(F),
    };
}
