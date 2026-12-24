//! Writes layout.zig as Slang, so that the shaders read exactly the structs that the engine fills in.
//! It runs while building, and nothing of it is in the engine.
const std = @import("std");
const gpu = @import("layout.zig");
const print = std.fmt.comptimePrint;

pub const text = made: {
    @setEvalBranchQuota(100_000);
    var out: []const u8 = "// Made from layout.zig while building. Change that instead.\n\n";
    for (@typeInfo(gpu).@"struct".decl_names) |name| out = out ++ declaration(name);
    break :made out;
};

fn declaration(comptime name: []const u8) []const u8 {
    const value = @field(gpu, name);
    if (@TypeOf(value) == comptime_int) return print("static const int {s} = {d};\n", .{ name, value });
    // Functions are only for Zig.
    if (@TypeOf(value) != type) return "";

    if (value == gpu.Push) return "[[vk::push_constant]] cbuffer Push" ++ fields(value) ++ "\n";
    return switch (@typeInfo(value)) {
        .@"struct" => "struct " ++ name ++ fields(value) ++ ";\n" ++ bitReaders(value),
        .@"enum" => |info| numbers(value, info.field_names),
        else => @compileError("the shaders cannot use " ++ name),
    };
}

fn fields(comptime Struct: type) []const u8 {
    const info = @typeInfo(Struct).@"struct";
    if (info.layout != .@"extern") @compileError(@typeName(Struct) ++ " has no fixed layout");

    var out: []const u8 = " {\n";
    for (info.field_names, info.field_types) |name, Field| out = out ++ "    " ++ typed(Field, name) ++ ";\n";
    return out ++ "}";
}

/// `float3 eye`, and for a list of rows `float4 side[3]`.
fn typed(comptime Field: type, comptime name: []const u8) []const u8 {
    return switch (@typeInfo(Field)) {
        .array => |array| typedArray(array.child, array.len, name),
        .@"enum" => if (@hasDecl(Field, "Item")) shortName(Field.Item) ++ "* " ++ name else "uint " ++ name,
        .@"struct" => |info| if (info.layout == .@"packed") "uint " ++ name else shortName(Field) ++ " " ++ name,
        else => number(Field) ++ " " ++ name,
    };
}

fn typedArray(comptime Child: type, comptime length: usize, comptime name: []const u8) []const u8 {
    if (@typeInfo(Child) == .array) return typed(Child, name) ++ print("[{d}]", .{length});
    if (length == 16) return "float4x4 " ++ name;
    if (Child == u8 and length == 4) return "uint " ++ name;
    return print("{s}{d} {s}", .{ number(Child), length, name });
}

fn number(comptime Number: type) []const u8 {
    return switch (Number) {
        f32 => "float",
        u32 => "uint",
        i32 => "int",
        else => @compileError("the shaders have no " ++ @typeName(Number)),
    };
}

fn shortName(comptime Type: type) []const u8 {
    if (Type == f32 or Type == u32 or Type == i32) return number(Type);

    const full = @typeName(Type);
    return full[std.mem.lastIndexOfScalar(u8, full, '.').? + 1 ..];
}

/// The names of an enum are numbers of their own in the shaders.
fn numbers(comptime Enum: type, comptime names: []const []const u8) []const u8 {
    const used_as_index = Enum == gpu.Read or Enum == gpu.Written;
    var out: []const u8 = "static const " ++ (if (used_as_index) "int" else "uint");
    for (names, 0..) |name, i| {
        const separator = if (i == 0) "" else ",";
        out = out ++ print("{s} {s} = {d}", .{ separator, name, @backingInt(@field(Enum, name)) });
    }
    return out ++ ";\n";
}

/// Functions for every field that is made of bits: `see(toon)` for `Toon.mode.see`.
fn bitReaders(comptime Struct: type) []const u8 {
    const info = @typeInfo(Struct).@"struct";
    var out: []const u8 = "";
    for (info.field_names, info.field_types) |name, Field| {
        if (@typeInfo(Field) != .@"struct" or @typeInfo(Field).@"struct".layout != .@"packed") continue;

        const packed_info = @typeInfo(Field).@"struct";
        for (packed_info.field_names, packed_info.field_types) |part, Part| {
            out = out ++ bitReader(Struct, name, Field, part, Part);
            if (@typeInfo(Part) == .@"enum") out = out ++ numbers(Part, @typeInfo(Part).@"enum".field_names);
        }
    }
    return out;
}

fn bitReader(comptime Struct: type, comptime name: []const u8, comptime Field: type, comptime part: []const u8, comptime Part: type) []const u8 {
    const first_bit = @bitOffsetOf(Field, part);
    // The highest bits have nothing above them to take away.
    const has_highest_bit = first_bit + @bitSizeOf(Part) == 32;
    const mask = if (has_highest_bit) "" else print(" & {d}", .{(1 << @bitSizeOf(Part)) - 1});
    return print("uint {s}({s} from) {{ return from.{s} >> {d}{s}; }}\n", .{ part, shortName(Struct), name, first_bit, mask });
}
