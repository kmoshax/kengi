//! Writes the structs and numbers of layout.zig as Slang, so that the shaders read exactly what the engine fills in.
//! It runs while building:  shaders <folder for what it writes>
const std = @import("std");
const gpu = @import("shaders");
/// The layout of each piece, in the order of the list.
const pieces = @import("layouts");
const print = std.fmt.comptimePrint;

const warning = "// Made from layout.zig while building. Change that instead.\n";

pub fn main(init: std.process.Init) !void {
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    var folder = try std.Io.Dir.cwd().createDirPathOpen(init.io, arguments[1], .{});
    defer folder.close(init.io);

    try folder.writeFile(init.io, .{ .sub_path = "gpu.slang", .data = comptime warning ++ declarations(gpu) });
    inline for (comptime namesIn(pieces), 0..) |name, place| {
        try folder.createDirPath(init.io, name);
        try folder.writeFile(init.io, .{ .sub_path = name ++ "/layout.slang", .data = comptime layoutOf(name, place) });
    }
    try folder.writeFile(init.io, .{ .sub_path = "pieces.slang", .data = comptime questions() });
}

fn layoutOf(comptime piece: []const u8, comptime place: usize) []const u8 {
    const where = print("/// Where `frame.pieces` has it.\nstatic const int {s}_place = {d};\n", .{ piece, place });
    return warning ++ "__exported import gpu;\n\n" ++ where ++ declarations(@field(pieces, piece));
}

/// `traceWorld` asks each piece that is in the world and `stops_rays` what a ray hits, and `isDry` those with `has_dry_places` whether a
/// place is one. Whoever has just come into the world or left it may still find pipelines that were made without this change.
fn questions() []const u8 {
    @setEvalBranchQuota(1_000_000);
    var imports: []const u8 = "";
    var constants: []const u8 = "";
    var calls: []const u8 = "";
    var answers: []const u8 = "";
    for (namesIn(pieces), 0..) |name, place| {
        if (!@field(pieces, name).stops_rays) continue;
        const Name = .{std.ascii.toUpper(name[0])} ++ name[1..];
        imports = imports ++ print("import {s}.rays;\n", .{name});
        constants = constants ++ print("[vk::constant_id({d})] const bool uses_{s} = false;\n", .{ place + 1, name });
        const is_here = print("uses_{s} && frame.pieces[{d}] != nullptr", .{ name, place });
        calls = calls ++ print("    if ({s}) trace{s}(ray, hit);\n", .{ is_here, Name });
        if (@hasDecl(@field(pieces, name), "has_dry_places")) {
            answers = answers ++ print("    if ({s} && isDryIn{s}(place)) return true;\n", .{ is_here, Name });
        }
    }

    return "// Made from the list of pieces in build.zig.\n__exported import hit;\n" ++ imports ++
        "\n// Set while a pipeline is made, from `Constants.uses` in drawing/pipelines.zig.\n" ++ constants ++
        "\n/// The nearest thing along a ray, if it is nearer than what was hit before.\nvoid traceWorld(Ray ray, inout Hit hit) {\n" ++ calls ++ "}\n" ++
        "\n/// Whether a place stays dry, although it is lower than the water around it.\nbool isDry(float3 place) {\n" ++ answers ++ "    return false;\n}\n";
}

fn namesIn(comptime Namespace: type) []const []const u8 {
    return @typeInfo(Namespace).@"struct".decl_names;
}

fn declarations(comptime Namespace: type) []const u8 {
    @setEvalBranchQuota(1_000_000);
    var out: []const u8 = "\n";
    for (namesIn(Namespace)) |name| out = out ++ declaration(Namespace, name);
    return out;
}

fn declaration(comptime Namespace: type, comptime name: []const u8) []const u8 {
    const value = @field(Namespace, name);
    if (@TypeOf(value) == comptime_int) return print("static const int {s} = {d};\n", .{ name, value });
    if (@TypeOf(value) == comptime_float) return print("static const float {s} = {d};\n", .{ name, value });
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
    if (@typeInfo(Child) == .array or @typeInfo(Child) == .@"enum") return typed(Child, name) ++ print("[{d}]", .{length});
    if (length == 16) return "float4x4 " ++ name;
    if (Child == u8 and length == 4) return "uint " ++ name;
    if (length > 4) return print("{s} {s}[{d}]", .{ number(Child), name, length });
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
