//! Writes shared/gpu.zig as Slang, so that the shaders read exactly the structs that the engine fills in.
//! It runs while building, and nothing of it is in the engine.
const std = @import("std");
const gpu = @import("../shared/gpu.zig");

pub const text = blk: {
    @setEvalBranchQuota(100_000);
    var out: []const u8 = "// Made from engine/shared/gpu.zig while building. Change that instead.\n\n";
    for (@typeInfo(gpu).@"struct".decl_names) |name| {
        const D = @TypeOf(@field(gpu, name));
        if (D == comptime_int) out = out ++ std.fmt.comptimePrint("static const int {s} = {d};\n", .{ name, @field(gpu, name) });
        if (D != type) continue;
        const T = @field(gpu, name);
        out = out ++ switch (@typeInfo(T)) {
            .@"struct" => if (T == gpu.Push) "[[vk::push_constant]] cbuffer Push" ++ fields(T) ++ "\n" else "struct " ++ name ++ fields(T) ++ ";\n" ++ bits(T),
            .@"enum" => |e| numbers(T, e.field_names),
            else => @compileError("the shaders cannot use " ++ name),
        };
    }
    break :blk out;
};

fn fields(comptime T: type) []const u8 {
    var out: []const u8 = " {\n";
    const info = @typeInfo(T).@"struct";
    if (info.layout != .@"extern") @compileError(@typeName(T) ++ " has no fixed layout");
    for (info.field_names, info.field_types) |name, F| out = out ++ "    " ++ typed(F, name) ++ ";\n";
    return out ++ "}";
}
/// `float3 eye`, and for a list of rows `float4 side[3]`.
fn typed(comptime F: type, comptime name: []const u8) []const u8 {
    return switch (@typeInfo(F)) {
        .array => |a| if (@typeInfo(a.child) == .array)
            typed(a.child, name) ++ std.fmt.comptimePrint("[{d}]", .{a.len})
        else if (a.len == 16)
            "float4x4 " ++ name
        else if (a.child == u8 and a.len == 4)
            "uint " ++ name
        else
            std.fmt.comptimePrint("{s}{d} {s}", .{ number(a.child), a.len, name }),
        .@"enum" => if (@hasDecl(F, "Item")) shortName(F.Item) ++ "* " ++ name else "uint " ++ name,
        .@"struct" => |s| if (s.layout == .@"packed") "uint " ++ name else shortName(F) ++ " " ++ name,
        else => number(F) ++ " " ++ name,
    };
}
fn number(comptime T: type) []const u8 {
    return switch (T) {
        f32 => "float",
        u32 => "uint",
        i32 => "int",
        else => @compileError("the shaders have no " ++ @typeName(T)),
    };
}
fn shortName(comptime T: type) []const u8 {
    if (T == f32 or T == u32 or T == i32) return number(T);
    const full = @typeName(T);
    return full[std.mem.lastIndexOfScalar(u8, full, '.').? + 1 ..];
}
/// The names of an enum are numbers of their own in the shaders.
fn numbers(comptime T: type, comptime names: []const []const u8) []const u8 {
    var out: []const u8 = "static const " ++ (if (T == gpu.Read or T == gpu.Written) "int" else "uint");
    for (names, 0..) |name, i| {
        out = out ++ std.fmt.comptimePrint("{s} {s} = {d}", .{ if (i == 0) "" else ",", name, @backingInt(@field(T, name)) });
    }
    return out ++ ";\n";
}
/// A function for each part of a number that is made of bits: `see(toon)` for `Toon.mode.see`.
fn bits(comptime T: type) []const u8 {
    var out: []const u8 = "";
    const info = @typeInfo(T).@"struct";
    for (info.field_names, info.field_types) |name, F| {
        if (@typeInfo(F) != .@"struct" or @typeInfo(F).@"struct".layout != .@"packed") continue;
        const inner = @typeInfo(F).@"struct";
        for (inner.field_names, inner.field_types) |part, P| {
            const at = @bitOffsetOf(F, part);
            // The highest bits have nothing above them to take away.
            const mask = if (at + @bitSizeOf(P) == 32) "" else std.fmt.comptimePrint(" & {d}", .{(1 << @bitSizeOf(P)) - 1});
            out = out ++ std.fmt.comptimePrint("uint {s}({s} from) {{ return from.{s} >> {d}{s}; }}\n", .{ part, shortName(T), name, at, mask });
            if (@typeInfo(P) == .@"enum") out = out ++ numbers(P, @typeInfo(P).@"enum".field_names);
        }
    }
    return out;
}
