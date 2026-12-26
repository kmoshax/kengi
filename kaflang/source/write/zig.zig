//! Writes a program that is understood as one Zig file.
const std = @import("std");
const borrowing = @import("borrowing.zig");
const calls = @import("calls.zig");
const interfaces = @import("interfaces.zig");
const last_uses = @import("last_uses.zig");
const lines = @import("lines.zig");
const program_ = @import("../check/program.zig");
const statements = @import("statements.zig");
const things = @import("things.zig");
const types = @import("types.zig");
const values = @import("values.zig");
const Error = @import("writer.zig").Error;
const Expr = @import("../check/code.zig").Expr;
const Function = program_.Function;
const Module = @import("../check/modules.zig").Module;
const Program = program_.Program;
const Writer = @import("writer.zig").Writer;

/// Who makes a program out of the Zig file, and what for.
pub const Purpose = enum {
    usual,
    /// The program tells what it gives back twice, too late or never. That takes time.
    watched,
    /// Somebody else than kaf makes it, and adds `core/native/apart.zig` as an object of its own.
    elsewhere,
};

pub fn write(arena: std.mem.Allocator, program: *const Program, purpose: Purpose) Error![]const u8 {
    var text: std.Io.Writer.Allocating = .init(arena);
    var writer: Writer = .{ .arena = arena, .out = &text.writer, .program = program, .helper_count = program.id_count };
    const w = &writer;
    try last_uses.findAll(w);

    try w.print("// Made by kaf. Changes in here are lost.\nconst std = @import(\"std\");\n", .{});
    const used = try libraries(arena, program);
    for (used) |module| {
        try w.print("const ", .{});
        try w.library(module);
        try w.print(" = @import(\"{f}\");\n", .{std.zig.fmtString(module.name)});
    }
    // A library can look here for what others offer it.
    try w.print("pub const libraries = [_]type{{", .{});
    for (used) |module| {
        try w.print(" ", .{});
        try w.library(module);
        try w.print(",", .{});
    }
    try w.print(" }};\n", .{});
    try w.print("pub const panic = core.Panic;\npub const debug = struct {{\npub const handleSegfault = core.fellOver;\n}};\n", .{});

    if (purpose == .watched) try w.print("pub const watches_memory = true;\n", .{});
    if (purpose == .elsewhere) try w.print("pub const tells_apart = true;\n", .{});
    if (isSlow(program)) try w.print("pub const waits_for_something_slow = true;\n", .{});

    for (program.structs.items) |structure| try structure_(w, structure);
    for (program.enums.items) |enumeration| try enumeration_(w, enumeration);
    try nativeTypes(w, used);
    for (program.interfaces.items) |interface| try interfaces.declare(w, interface);
    for (program.kinds.items) |kind| try things.declareKind(w, kind);
    for (program.things.items) |thing| try things.declareThing(w, thing);
    try things.nativeKinds(w);
    for (program.constants.items) |constant| try constant_(w, constant);
    for (program.functions.items) |function| if (!function.native) try function_(w, function);
    try main(w);

    var all: std.Io.Writer.Allocating = .init(arena);
    try all.writer.writeAll(text.written());
    try lines.list(text.written(), &all.writer);
    return all.written();
}

/// Whether it uses a `native on`.
fn isSlow(program: *const Program) bool {
    for (program.functions.items) |function| if (function.native and function.waits) return true;
    return false;
}

/// Those that have a Zig file of their own. Every program needs the core.
pub fn libraries(arena: std.mem.Allocator, program: *const Program) ![]const *Module {
    var found: std.ArrayList(*Module) = .empty;
    try addOnce(arena, &found, coreOf(program));
    for (program.functions.items) |function| {
        if (function.native) try addOnce(arena, &found, function.scope.module);
    }
    for (program.structs.items) |structure| {
        const is_own = structure.declared.native;
        if (is_own) try addOnce(arena, &found, structure.scope.module);
    }
    for (program.kinds.items) |kind| {
        if (kind.declared.native) try addOnce(arena, &found, kind.scope.module);
    }
    return found.items;
}

/// `@import("root").types.water.Wave` is how a library says a type in Zig that it has written in kaflang.
fn nativeTypes(w: *Writer, used: []const *Module) Error!void {
    try w.print("\npub const types = struct {{\n", .{});
    for (used) |module| {
        try w.print("pub const ", .{});
        try w.library(module);
        try w.print(" = struct {{\n", .{});
        for (w.program.structs.items) |structure| try nativeType(w, module, structure);
        for (w.program.enums.items) |enumeration| try nativeType(w, module, enumeration);
        try w.print("}};\n", .{});
    }
    try w.print("}};\n", .{});
}

fn nativeType(w: *Writer, module: *const Module, made: anytype) Error!void {
    const declared = made.declared;
    if (made.scope.module != module or declared.generics.len > 0) return;
    if (@hasField(@TypeOf(declared.*), "native") and declared.native) return;
    try w.print("pub const ", .{});
    try w.field(declared.name.text);
    try w.print(" = ", .{});
    try types.write(w, made.type);
    try w.print(";\n", .{});
}

fn coreOf(program: *const Program) *Module {
    return program.failure.?.is.structure.scope.module;
}

fn addOnce(arena: std.mem.Allocator, list: *std.ArrayList(*Module), module: *Module) !void {
    if (std.mem.indexOfScalar(*Module, list.items, module) == null) try list.append(arena, module);
}

fn structure_(w: *Writer, structure: *const program_.Struct) Error!void {
    if (structure.declared.native) return;
    try w.print("\nconst ", .{});
    try types.write(w, structure.type);
    try w.print(" = struct {{\npub const kaf_name = \"{f}\";\n", .{std.zig.fmtString(structure.name)});
    try fields(w, structure.fields);
    if (structure.is_data) try usual(w, structure.fields);
    try w.print("}};\n", .{});
}

/// What the fields are when nothing is said about them, for libraries that make such a value from something else.
fn usual(w: *Writer, list: []const program_.Field) Error!void {
    try w.print("pub const kaf_usual = struct {{\n", .{});
    for (list) |field| {
        const value = field.default orelse continue;
        try w.print("pub fn ", .{});
        try w.field(field.name);
        try w.print("() ", .{});
        try types.write(w, field.type);
        try w.print(" {{\nreturn ", .{});
        try values.kept(w, value);
        try w.print(";\n}}\n", .{});
    }
    try w.print("}};\n", .{});
}

fn fields(w: *Writer, list: []const program_.Field) Error!void {
    for (list) |field| {
        try w.field(field.name);
        try w.print(": ", .{});
        try fieldType(w, field);
        try w.print(",\n", .{});
    }
}

fn fieldType(w: *Writer, field: program_.Field) Error!void {
    if (field.deep) try w.print("core.Deep(", .{});
    try types.write(w, field.type);
    if (field.deep) try w.print(")", .{});
}

fn enumeration_(w: *Writer, enumeration: *const program_.Enum) Error!void {
    const carries_something = for (enumeration.cases) |case| {
        if (case.carries.len > 0 or case.inside != null) break true;
    } else false;

    try w.print("\nconst ", .{});
    try types.write(w, enumeration.type);
    try w.print(" = {s} {{\n", .{if (carries_something) "union(enum)" else "enum"});
    for (enumeration.cases) |case| {
        try w.field(case.name);
        if (case.inside) |inside| {
            try w.print(": ", .{});
            try types.write(w, inside.type);
        } else if (case.carries.len > 0) {
            try w.print(": struct {{\n", .{});
            try fields(w, case.carries);
            if (enumeration.is_data) try usual(w, case.carries);
            try w.print("}}", .{});
        }
        try w.print(",\n", .{});
    }
    try w.print("}};\n", .{});
    for (enumeration.has, 0..) |field, i| try caseField(w, enumeration, field, i);
}

fn caseField(w: *Writer, enumeration: *const program_.Enum, field: program_.Field, index: usize) Error!void {
    try w.print("\nfn ", .{});
    try calls.caseFieldName(w, enumeration, index);
    try w.print("(of: ", .{});
    try types.write(w, enumeration.type);
    try w.print(") ", .{});
    try types.write(w, field.type);
    try w.print(" {{\nreturn switch (of) {{\n", .{});
    for (enumeration.cases) |case| {
        try w.print(".", .{});
        try w.field(case.name);
        try w.print(" => ", .{});
        try values.kept(w, case.values[index]);
        try w.print(",\n", .{});
    }
    try w.print("}};\n}}\n", .{});
}

/// What Zig cannot work out while compiling is worked out before `main`.
fn constant_(w: *Writer, constant: *const program_.Constant) Error!void {
    const is_known = isKnown(constant.value);
    try w.print("{s} ", .{if (is_known) "const" else "var"});
    try w.name(constant.name, constant.id);
    try w.print(": ", .{});
    try types.write(w, constant.value.type);
    try w.print(" = ", .{});
    if (is_known) try values.write(w, constant.value) else try w.print("undefined", .{});
    try w.print(";\n", .{});
}

fn isKnown(value: *const Expr) bool {
    return switch (value.is) {
        .whole, .decimal, .text, .letter, .boolean, .null => true,
        .constant => |constant| isKnown(constant.value),
        .minus, .not, .fill => |inside| isKnown(inside),
        .two => |two| value.type.is == .number and !value.type.is.number.whole and isKnown(two.left) and isKnown(two.right),
        .convert => |inside| (value.type.is == .number or value.type.is == .maybe) and isKnown(inside),
        .list => |parts| allKnown(parts),
        .make => |parts| !borrowing.goesDeep(value) and allKnown(parts),
        .repeated => |repeated| isKnown(repeated.value) and isKnown(repeated.count),
        .case => |case| !borrowing.goesDeep(value) and allKnown(case.carries),
        else => false,
    };
}

fn allKnown(list: []const *const Expr) bool {
    for (list) |value| if (!isKnown(value)) return false;
    return true;
}

fn function_(w: *Writer, function: *const Function) Error!void {
    try lines.leave(w);
    w.place = .{ .function = function, .gives = function.gives, .in_core = function.scope.module == coreOf(w.program) };
    try w.print("\nfn ", .{});
    try calls.functionName(w, function);
    try w.print("(", .{});
    if (function.self) |self| {
        try received(w, self, function.changes_self and !self.type.isThing());
        try w.print(", ", .{});
    }
    for (function.receives) |each| {
        try received(w, each.local, each.local.lent);
        try w.print(", ", .{});
    }
    try w.print(") ", .{});
    try types.write(w, function.gives);
    try w.print(" {{\n", .{});
    if (function.self) |self| try begin(w, self);
    for (function.receives) |each| try begin(w, each.local);
    try statements.body(w, function.body.?, function.gives);
    try w.print("}}\n", .{});
}

fn received(w: *Writer, local: *const program_.Local, is_pointer: bool) Error!void {
    // Whatever is lent to be changed is lent only once at a time, which the check sees to.
    if (is_pointer) try w.print("noalias ", .{});
    try statements.captured(w, local, howReceived(w, local));
    try w.print(": {s}", .{if (is_pointer) "*" else ""});
    try types.write(w, local.type);
}

fn begin(w: *Writer, local: *const program_.Local) Error!void {
    try statements.settle(w, local, howReceived(w, local));
}

fn howReceived(w: *const Writer, local: *const program_.Local) statements.Settled {
    const kept = w.kept.get(local) orelse return .shown;
    return if (kept == .surely) .moved else .given;
}

fn main(w: *Writer) Error!void {
    const function = w.program.main orelse return;
    try lines.leave(w);
    w.place = .{};
    try w.print("\npub fn main(init: std.process.Init.Minimal) u8 {{\nvar given = core.start(init);\ndefer core.end();\ndefer core.drop(&given);\n", .{});
    for (w.program.constants.items) |constant| {
        if (isKnown(constant.value)) continue;
        try w.name(constant.name, constant.id);
        try w.print(" = ", .{});
        try values.kept(w, constant.value);
        try w.print(";\ndefer core.drop(&", .{});
        try w.name(constant.name, constant.id);
        try w.print(");\n", .{});
    }

    // The constants stay until everybody has finished.
    try w.print("defer core.finishAll();\n", .{});
    const may_fail = function.gives.is == .fails;
    if (may_fail) try w.print("switch (", .{});
    try calls.begin(w, function);
    if (function.receives.len > 0) {
        const is_kept = w.kept.contains(function.receives[0].local);
        try w.print("{s}", .{if (is_kept) "core.take(&given)" else "given"});
    }
    try calls.end(w, function, function.gives);
    if (!may_fail) return w.print(";\nreturn 0;\n}}\n", .{});

    const any = types.anyMistake(w).is.interface;
    const message = for (any.promises, 0..) |promise, i| {
        if (std.mem.eql(u8, promise.name, "message")) break i;
    } else unreachable;
    try w.print(") {{\n.good => return 0,\n.bad => |bad| {{\nvar why = bad;\ndefer core.drop(&why);\nvar words = why.table.ask_{d}(why.hidden.value.?);\ndefer core.drop(&words);\ncore.complain(words);\nreturn 1;\n}},\n}}\n}}\n", .{message});
}
