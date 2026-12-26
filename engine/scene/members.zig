//! Plain structs in files, by the names of what is in them. A program whose struct has other fields can still read what stayed the same.
const std = @import("std");

/// One value inside of a struct. `name` is made from where it is and what type it has.
pub const Member = extern struct { name: u64, at: u32, size: u32 };

/// A struct may hold no pointers, because they mean nothing to the program that reads it.
pub fn membersOf(comptime T: type) []const Member {
    const all = comptime all: {
        @setEvalBranchQuota(1_000_000);
        const list = membersAt(T, "", 0);
        break :all list[0..list.len].*;
    };
    return &all;
}

/// Everything that has the same name and type is taken from `bytes`. The rest of `to` stays as it is.
pub fn give(to: anytype, members: []const Member, bytes: []const u8) void {
    const T = @typeInfo(@TypeOf(to)).pointer.child;
    const memory = std.mem.asBytes(to);
    for (membersOf(T)) |own| {
        for (members) |other| {
            const is_same = own.name == other.name and own.size == other.size and @as(u64, other.at) + other.size <= bytes.len;
            if (is_same) @memcpy(memory[own.at..][0..own.size], bytes[other.at..][0..own.size]);
        }
    }
}

fn membersAt(comptime T: type, comptime path: []const u8, comptime at: u32) []const Member {
    var members: []const Member = &.{};
    switch (@typeInfo(T)) {
        .@"struct" => |info| if (info.layout != .@"packed") {
            for (info.field_names, info.field_types) |name, Inside| {
                if (@sizeOf(Inside) == 0) continue;
                members = members ++ membersAt(Inside, path ++ "." ++ name, at + @offsetOf(T, name));
            }
            return members;
        },
        .array => |info| if (@typeInfo(info.child) == .@"struct") {
            for (0..info.len) |index| {
                const name = std.fmt.comptimePrint("{s}[{d}]", .{ path, index });
                members = members ++ membersAt(info.child, name, at + index * @sizeOf(info.child));
            }
            return members;
        },
        else => {},
    }
    return &.{.{ .name = std.hash.Fnv1a_64.hash(path ++ ": " ++ formOf(T)), .at = at, .size = @sizeOf(T) }};
}

/// Says all that decides about its bytes.
pub fn formOf(comptime T: type) []const u8 {
    return switch (@typeInfo(T)) {
        .pointer => @compileError("a " ++ @typeName(T) ++ " means nothing to another program"),
        .optional => |info| "?" ++ formOf(info.child),
        .array => |info| std.fmt.comptimePrint("[{d}]{s}", .{ info.len, formOf(info.child) }),
        .@"enum" => |info| names: {
            var text: []const u8 = "one of";
            for (info.field_names) |name| text = text ++ " " ++ name;
            break :names text;
        },
        .@"struct" => |info| fields: {
            var text: []const u8 = "{";
            for (info.field_names, info.field_types) |name, Inside| text = text ++ name ++ ": " ++ formOf(Inside) ++ ", ";
            break :fields text ++ "}";
        },
        else => @typeName(T),
    };
}
