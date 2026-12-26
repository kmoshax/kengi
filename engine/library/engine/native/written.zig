//! Values as whole numbers: always as many of them, and everything in the same place. So it is easy to say what has changed, and that
//! is all the network sends. What a value does not have at the moment is written as zeros.
//!
//! What has a fraction is kept to a 12000th of its unit: 0.08 mm, or 17 seconds of an arc. A tick is exactly 200 of them, and every number
//! with up to three digits after its point stays what it is.
const std = @import("std");
const worlds = @import("world.zig");
const things = worlds.things;

const parts = 12000;
/// Whatever would be further from zero than this has no end.
const endless = 1 << 62;
const no_number = std.math.minInt(i64);

/// One number of a value.
pub const Part = struct { name: []const u8, type: []const u8 };

/// All numbers of a `T`, in the order in which they are written.
pub fn partsOf(comptime T: type, comptime name: []const u8) []const Part {
    return switch (@typeInfo(T)) {
        .void => &.{},
        .bool, .int => &.{.{ .name = name, .type = @typeName(T) }},
        .float => &.{.{ .name = name, .type = std.fmt.comptimePrint("{d}ths", .{parts}) }},
        .@"enum" => |info| &.{.{ .name = name, .type = "one of" ++ listed(info.field_names) }},
        inline .vector, .array => |info| all: {
            var all: []const Part = &.{};
            for (0..info.len) |index| all = all ++ partsOf(info.child, std.fmt.comptimePrint("{s}[{d}]", .{ name, index }));
            break :all all;
        },
        .optional => |info| [_]Part{.{ .name = name ++ "?", .type = "is there" }} ++ partsOf(info.child, name),
        .@"union" => |info| [_]Part{.{ .name = name, .type = "one of" ++ listed(info.field_names) }} ++
            partsOfAll(info.field_names, info.field_types, name),
        .@"struct" => |info| if (isThing(T))
            &.{.{ .name = name, .type = if (@hasDecl(T, "word")) T.word else "thing" ++ words }}
        else
            partsOfAll(info.field_names, info.field_types, name),
        else => @compileError("a " ++ @typeName(T) ++ " cannot be sent"),
    };
}

fn partsOfAll(comptime names: []const [:0]const u8, comptime Types: []const type, comptime of: []const u8) []const Part {
    var all: []const Part = &.{};
    for (names, Types) |name, T| all = all ++ partsOf(T, if (of.len > 0) of ++ "." ++ name else name);
    return all;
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

/// How many numbers a `T` is.
pub fn widthOf(comptime T: type) u32 {
    return switch (@typeInfo(T)) {
        .void => 0,
        .bool, .int, .float, .@"enum" => 1,
        inline .vector, .array => |info| info.len * widthOf(info.child),
        .optional => |info| 1 + widthOf(info.child),
        .@"union" => |info| 1 + widthOfAll(info.field_types),
        .@"struct" => |info| if (isThing(T)) 1 else widthOfAll(info.field_types),
        else => @compileError("a " ++ @typeName(T) ++ " cannot be sent"),
    };
}

fn widthOfAll(comptime Types: []const type) u32 {
    var width: u32 = 0;
    for (Types) |T| width += widthOf(T);
    return width;
}

/// Another number for each type, and never 0.
pub fn meaningOf(comptime T: type) u32 {
    return comptime number: {
        var hash: std.hash.Fnv1a_32 = .init();
        for (partsOf(T, "")) |part| {
            hash.update(part.name);
            hash.update(part.type);
        }
        break :number hash.final() | 1;
    };
}

/// What others get when this is sent. Whoever goes on with it is where they are.
pub fn asSent(value: anytype) @TypeOf(value) {
    var numbers: [widthOf(@TypeOf(value))]i64 = undefined;
    var out: Writer = .{ .left = &numbers };
    out.write(value);
    var in: Reader = .{ .left = &numbers };
    return in.read(@TypeOf(value)) catch unreachable;
}

/// A thing as one number.
const Packed = packed struct(i64) { thing: u16, slot: u16, life: u16, rest: u16 = 0 };

pub const Writer = struct {
    /// Exactly what is still to be written.
    left: []i64,

    pub fn write(self: *Writer, value: anytype) void {
        const T = @TypeOf(value);
        switch (@typeInfo(T)) {
            .void => {},
            .bool => self.put(@intFromBool(value)),
            .int => |info| self.put(if (info.bits == 64) @bitCast(value) else value),
            .float => self.put(toParts(value)),
            inline .vector, .array => |info| for (@as([info.len]info.child, value)) |part| self.write(part),
            .@"enum" => |info| inline for (info.field_names, 0..) |name, index| {
                if (value == @field(T, name)) self.put(index);
            },
            .optional => |info| {
                self.write(value != null);
                if (value) |inside| self.write(inside) else self.skip(info.child);
            },
            .@"union" => |info| {
                const case = std.meta.activeTag(value);
                inline for (info.field_names, 0..) |name, index| {
                    if (case == @field(info.tag_type.?, name)) self.put(index);
                }
                inline for (info.field_names, info.field_types) |name, Inside| {
                    if (case == @field(info.tag_type.?, name)) self.write(@field(value, name)) else self.skip(Inside);
                }
            },
            .@"struct" => |info| if (comptime isThing(T)) {
                self.put(@bitCast(Packed{ .thing = value.at.thing, .slot = value.at.slot, .life = value.at.life }));
            } else inline for (info.field_names) |name| self.write(@field(value, name)),
            else => comptime unreachable,
        }
    }

    pub fn skip(self: *Writer, comptime T: type) void {
        const width = comptime widthOf(T);
        @memset(self.left[0..width], 0);
        self.left = self.left[width..];
    }

    pub fn put(self: *Writer, number: i64) void {
        self.left[0] = number;
        self.left = self.left[1..];
    }
};

/// Numbers from a network can be anything, so what no `T` can be is an error.
pub const Reader = struct {
    left: []const i64,

    pub const Error = error{Impossible};

    pub fn read(self: *Reader, comptime T: type) Error!T {
        switch (@typeInfo(T)) {
            .void => return {},
            .bool => return switch (self.take()) {
                0 => false,
                1 => true,
                else => error.Impossible,
            },
            .int => |info| return if (info.bits == 64) @bitCast(self.take()) else std.math.cast(T, self.take()) orelse error.Impossible,
            .float => return @floatCast(fromParts(self.take())),
            inline .vector, .array => |info| {
                var all: [info.len]info.child = undefined;
                for (&all) |*part| part.* = try self.read(info.child);
                return all;
            },
            .@"enum" => |info| {
                const wanted = self.take();
                inline for (info.field_names, 0..) |name, index| if (wanted == index) return @field(T, name);
                return error.Impossible;
            },
            .optional => |info| {
                if (try self.read(bool)) return try self.read(info.child);
                self.skip(info.child);
                return null;
            },
            .@"union" => |info| {
                const wanted = self.take();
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
        const is: Packed = @bitCast(self.take());
        if (is.thing >= things.len) return error.Impossible;
        if (T == worlds.Entity) return .of(.{ .thing = is.thing, .slot = is.slot, .life = is.life });
        return .{ .at = .{ .thing = T.index(), .slot = is.slot, .life = is.life } };
    }

    pub fn skip(self: *Reader, comptime T: type) void {
        self.left = self.left[comptime widthOf(T)..];
    }

    pub fn take(self: *Reader) i64 {
        defer self.left = self.left[1..];
        return self.left[0];
    }
};

fn toParts(value: f64) i64 {
    if (std.math.isNan(value)) return no_number;
    const number = @round(value * parts);
    if (@abs(number) >= endless) return if (number > 0) endless else -endless;
    return @intFromFloat(number);
}

fn fromParts(number: i64) f64 {
    if (number == no_number) return std.math.nan(f64);
    if (number >= endless) return std.math.inf(f64);
    if (number <= -endless) return -std.math.inf(f64);
    return @as(f64, @floatFromInt(number)) / parts;
}
