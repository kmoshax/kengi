//! Values as bytes: always as many of them, and everything in the same place. Two worlds in a row are then nearly equal, and the
//! network sends only what differs. What a value does not have at the moment is written as zeros.
const std = @import("std");
const worlds = @import("world.zig");
const things = worlds.things;

/// One piece of a value.
pub const Part = struct { name: []const u8, type: []const u8, size: u32 };

/// All pieces of a `T`, in the order in which they are written.
pub fn partsOf(comptime T: type, comptime name: []const u8) []const Part {
    return switch (@typeInfo(T)) {
        .void => &.{},
        .bool, .int, .float, .vector => &.{.{ .name = name, .type = @typeName(T), .size = sizeOf(T) }},
        .@"enum" => |info| &.{.{ .name = name, .type = "one of" ++ listed(info.field_names), .size = sizeOf(T) }},
        .array => |info| parts: {
            var parts: []const Part = &.{};
            for (0..info.len) |index| parts = parts ++ partsOf(info.child, std.fmt.comptimePrint("{s}[{d}]", .{ name, index }));
            break :parts parts;
        },
        .optional => |info| [_]Part{.{ .name = name ++ "?", .type = "is there", .size = sizeOf(bool) }} ++ partsOf(info.child, name),
        .@"union" => |info| [_]Part{.{ .name = name, .type = "one of" ++ listed(info.field_names), .size = sizeOf(u16) }} ++
            partsOfAll(info.field_names, info.field_types, name),
        .@"struct" => |info| if (isThing(T))
            &.{.{ .name = name, .type = if (@hasDecl(T, "word")) T.word else "thing" ++ words, .size = sizeOf(T) }}
        else
            partsOfAll(info.field_names, info.field_types, name),
        else => @compileError("a " ++ @typeName(T) ++ " cannot be sent"),
    };
}

fn partsOfAll(comptime names: []const [:0]const u8, comptime Types: []const type, comptime of: []const u8) []const Part {
    var parts: []const Part = &.{};
    for (names, Types) |name, T| parts = parts ++ partsOf(T, if (of.len > 0) of ++ "." ++ name else name);
    return parts;
}

fn listed(comptime names: []const [:0]const u8) []const u8 {
    var text: []const u8 = "";
    for (names) |name| text = text ++ " " ++ name;
    return text;
}

/// All that the game declares, because a thing is written as its number among them.
const words = text: {
    var text: []const u8 = "";
    for (things) |Known| text = text ++ " " ++ Known.word;
    break :text text;
};

fn isThing(comptime T: type) bool {
    return @hasDecl(T, "is_thing");
}

pub fn sizeOf(comptime T: type) u32 {
    return switch (@typeInfo(T)) {
        .void => 0,
        .bool => 1,
        .int => |info| std.math.divCeil(u32, info.bits, 8) catch unreachable,
        .float => |info| info.bits / 8,
        inline .vector, .array => |info| info.len * sizeOf(info.child),
        .@"enum" => sizeOf(u16),
        .optional => |info| sizeOf(bool) + sizeOf(info.child),
        .@"union" => |info| sizeOf(u16) + sizeOfAll(info.field_types),
        .@"struct" => |info| if (isThing(T)) 3 * sizeOf(u16) else sizeOfAll(info.field_types),
        else => @compileError("a " ++ @typeName(T) ++ " cannot be sent"),
    };
}

fn sizeOfAll(comptime Types: []const type) u32 {
    var size: u32 = 0;
    for (Types) |T| size += sizeOf(T);
    return size;
}

/// The number of whole bytes that holds an `Int`.
fn Whole(comptime Int: type) type {
    return std.math.ByteAlignedInt(Int);
}

pub const Writer = struct {
    /// Exactly what is still to be written.
    left: []u8,

    pub fn write(self: *Writer, value: anytype) void {
        const T = @TypeOf(value);
        switch (@typeInfo(T)) {
            .void => {},
            .bool => self.write(@as(u8, @intFromBool(value))),
            .int => std.mem.writeInt(Whole(T), self.take(sizeOf(T)), value, .little),
            .float => |info| self.write(@as(@Int(.unsigned, info.bits), @bitCast(value))),
            inline .vector, .array => |info| for (@as([info.len]info.child, value)) |part| self.write(part),
            .@"enum" => |info| inline for (info.field_names, 0..) |name, index| {
                if (value == @field(T, name)) self.write(@as(u16, index));
            },
            .optional => |info| {
                self.write(value != null);
                if (value) |inside| self.write(inside) else self.skip(info.child);
            },
            .@"union" => |info| {
                const case = std.meta.activeTag(value);
                inline for (info.field_names, 0..) |name, index| {
                    if (case == @field(info.tag_type.?, name)) self.write(@as(u16, index));
                }
                inline for (info.field_names, info.field_types) |name, Inside| {
                    if (case == @field(info.tag_type.?, name)) self.write(@field(value, name)) else self.skip(Inside);
                }
            },
            .@"struct" => |info| if (comptime isThing(T)) {
                for ([_]u16{ value.at.thing, value.at.slot, value.at.life }) |number| self.write(number);
            } else inline for (info.field_names) |name| self.write(@field(value, name)),
            else => comptime unreachable,
        }
    }

    pub fn skip(self: *Writer, comptime T: type) void {
        @memset(self.take(sizeOf(T)), 0);
    }

    fn take(self: *Writer, comptime size: u32) *[size]u8 {
        defer self.left = self.left[size..];
        return self.left[0..size];
    }
};

/// Bytes from a network can be anything, so what no `T` can be is an error.
pub const Reader = struct {
    left: []const u8,

    pub const Error = error{Impossible};

    pub fn read(self: *Reader, comptime T: type) Error!T {
        switch (@typeInfo(T)) {
            .void => return {},
            .bool => return switch (try self.read(u8)) {
                0 => false,
                1 => true,
                else => error.Impossible,
            },
            .int => return std.math.cast(T, std.mem.readInt(Whole(T), self.take(sizeOf(T)), .little)) orelse error.Impossible,
            .float => |info| return @bitCast(try self.read(@Int(.unsigned, info.bits))),
            inline .vector, .array => |info| {
                var parts: [info.len]info.child = undefined;
                for (&parts) |*part| part.* = try self.read(info.child);
                return parts;
            },
            .@"enum" => |info| {
                const wanted = try self.read(u16);
                inline for (info.field_names, 0..) |name, index| if (wanted == index) return @field(T, name);
                return error.Impossible;
            },
            .optional => |info| {
                if (try self.read(bool)) return try self.read(info.child);
                self.skip(info.child);
                return null;
            },
            .@"union" => |info| {
                const wanted = try self.read(u16);
                var found: ?T = null;
                inline for (info.field_names, info.field_types, 0..) |name, Inside, index| {
                    if (wanted == index) found = @unionInit(T, name, try self.read(Inside)) else self.skip(Inside);
                }
                return found orelse error.Impossible;
            },
            .@"struct" => |info| {
                if (comptime isThing(T)) return self.readThing(T);
                var value: T = undefined;
                inline for (info.field_names, info.field_types) |name, Inside| @field(value, name) = try self.read(Inside);
                return value;
            },
            else => comptime unreachable,
        }
    }

    fn readThing(self: *Reader, comptime T: type) Error!T {
        const thing = try self.read(u16);
        const slot = try self.read(u16);
        const life = try self.read(u16);
        if (thing >= things.len) return error.Impossible;
        if (T == worlds.Entity) return .of(.{ .thing = thing, .slot = slot, .life = life });
        return .{ .at = .{ .thing = T.index(), .slot = slot, .life = life } };
    }

    pub fn skip(self: *Reader, comptime T: type) void {
        _ = self.take(sizeOf(T));
    }

    fn take(self: *Reader, comptime size: u32) *const [size]u8 {
        defer self.left = self.left[size..];
        return self.left[0..size];
    }
};
