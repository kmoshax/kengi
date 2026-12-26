//! A value as lines of text that a person can read and change, one for each part of it. What a line says that no longer means anything is
//! left out, and what no line says stays as it is.
const std = @import("std");

pub fn write(comptime T: type, value: *const T, comptime name: []const u8, out: *std.Io.Writer) !void {
    switch (@typeInfo(T)) {
        .float => try out.print("{s} = {d}\n", .{ name, value.* }),
        .int => try out.print("{s} = {d}\n", .{ name, value.* }),
        .bool => try out.print("{s} = {}\n", .{ name, value.* }),
        .optional => |info| if (value.*) |*inside| try write(info.child, inside, name, out) else try out.print("{s} = none\n", .{name}),
        .@"enum" => try out.print("{s} = {t}\n", .{ name, value.* }),
        .@"struct" => |info| if (@hasDecl(T, "is_each_case")) {
            inline for (comptime T.cases(), 0..) |case, index| try write(T.Value, &value.values[index], name ++ "." ++ @tagName(case), out);
        } else inline for (info.field_names, info.field_types) |own, Inside| {
            try write(Inside, &@field(value, own), name ++ "." ++ own, out);
        },
        .array => |info| inline for (0..info.len) |index| {
            try write(info.child, &value[index], std.fmt.comptimePrint("{s}[{d}]", .{ name, index }), out);
        },
        else => @compileError("a " ++ @typeName(T) ++ " in settings cannot be kept in a file, only numbers, enums, structs and arrays of them"),
    }
}

pub fn read(comptime T: type, value: *T, comptime name: []const u8, text: []const u8) void {
    var all = std.mem.tokenizeScalar(u8, text, '\n');
    while (all.next()) |line| {
        const of, const said = std.mem.cutScalar(u8, line, '=') orelse continue;
        give(T, value, name, std.mem.trim(u8, of, " "), std.mem.trim(u8, said, " \r"));
    }
}

fn give(comptime T: type, value: *T, comptime name: []const u8, of: []const u8, said: []const u8) void {
    switch (@typeInfo(T)) {
        .@"struct" => |info| if (@hasDecl(T, "is_each_case")) {
            inline for (comptime T.cases(), 0..) |case, index| give(T.Value, &value.values[index], name ++ "." ++ @tagName(case), of, said);
        } else inline for (info.field_names, info.field_types) |own, Inside| {
            give(Inside, &@field(value, own), name ++ "." ++ own, of, said);
        },
        .array => |info| inline for (0..info.len) |index| {
            give(info.child, &value[index], std.fmt.comptimePrint("{s}[{d}]", .{ name, index }), of, said);
        },
        else => if (std.mem.eql(u8, name, of)) {
            value.* = parse(T, said) orelse return;
        },
    }
}

fn parse(comptime T: type, said: []const u8) ?T {
    return switch (@typeInfo(T)) {
        .float => number: {
            const number = std.fmt.parseFloat(T, said) catch return null;
            break :number if (std.math.isFinite(number)) number else null;
        },
        .int => std.fmt.parseInt(T, said, 10) catch null,
        .bool => if (std.mem.eql(u8, said, "true")) true else if (std.mem.eql(u8, said, "false")) false else null,
        .@"enum" => std.meta.stringToEnum(T, said),
        .optional => |info| if (std.mem.eql(u8, said, "none")) @as(T, null) else @as(T, parse(info.child, said) orelse return null),
        else => comptime unreachable,
    };
}
