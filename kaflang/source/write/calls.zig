//! Functions as Zig sees them: how they are named, called, and handed around.
const std = @import("std");
const code = @import("../check/code.zig");
const homes = @import("homes.zig");
const interfaces = @import("interfaces.zig");
const program = @import("../check/program.zig");
const statements = @import("statements.zig");
const types = @import("types.zig");
const values = @import("values.zig");
const Error = @import("writer.zig").Error;
const Expr = code.Expr;
const Function = program.Function;
const Type = @import("../check/types.zig").Type;
const Writer = @import("writer.zig").Writer;

const Call = @FieldType(Expr.Is, "call");

pub fn write(w: *Writer, call: Call, value: *const Expr, want: values.Want) Error!void {
    const home = try homes.open(w, value, try operands(w, call));
    const may_be_part = mayGivePart(call.function) and (want == .kept or home != null or value.type.is == .fails);
    if (may_be_part) try w.print("core.owned(", .{});
    try direct(w, call, value.type);
    if (may_be_part) try w.print(")", .{});
    try homes.close(w, home);
}

/// What is written in Zig may give a part of what it only looks at.
pub fn mayGivePart(function: *const Function) bool {
    return function.native and !function.changes_self and function.gives.holdsMemory();
}

pub fn operands(w: *Writer, call: Call) Error![]const homes.Operand {
    var all: std.ArrayList(homes.Operand) = .empty;
    if (call.self) |self| try all.append(w.arena, .{ .value = self, .how = if (lendsSelf(call)) .lent else .seen });
    for (call.values) |value| try all.append(w.arena, switch (value.is) {
        .lend => |place| .{ .value = place, .how = .lent },
        else => .{ .value = value, .how = if (keeps(call.function)) .kept else .seen },
    });
    return all.items;
}

fn lendsSelf(call: Call) bool {
    return call.function.changes_self and !call.self.?.type.isThing();
}

/// Native code that changes something owns what it is given.
fn keeps(function: *const Function) bool {
    return function.native and function.changes_self;
}

fn direct(w: *Writer, call: Call, type_: *const Type) Error!void {
    const function = call.function;
    try begin(w, function);
    if (call.self) |self| {
        if (lendsSelf(call)) {
            try w.print("&", .{});
            try values.place(w, self);
        } else try values.write(w, self);
        try w.print(", ", .{});
    }
    for (call.values) |value| {
        if (keeps(function)) try values.kept(w, value) else try values.write(w, value);
        try w.print(", ", .{});
    }
    try end(w, function, type_);
}

/// Passes on everything that somebody else received. What comes back shares nothing.
pub fn passOn(w: *Writer, function: *const Function, comptime given_name: []const u8, args: anytype, self: ?[]const u8) Error!void {
    const may_be_part = mayGivePart(function);
    if (may_be_part) try w.print("core.owned(", .{});
    try begin(w, function);
    if (self) |name| try w.print("{s}, ", .{name});
    for (0..function.receives.len) |i| try w.print(given_name ++ ", ", args ++ .{i});
    try end(w, function, function.gives);
    if (may_be_part) try w.print(")", .{});
}

/// Up to the opening bracket.
pub fn begin(w: *Writer, function: *const Function) Error!void {
    if (!function.native) {
        try functionName(w, function);
        return w.print("(", .{});
    }

    if (function.gives.is == .fails) try w.print("(switch (", .{});
    if (function.owner) |owner| {
        try types.home(w, owner);
    } else try w.library(function.scope.module);
    try w.print(".", .{});
    try w.field(function.name);
    try w.print("(", .{});
}

/// Native code says what went wrong in words, which become a `Failure`.
pub fn end(w: *Writer, function: *const Function, type_: *const Type) Error!void {
    try w.print(")", .{});
    if (!function.native or type_.is != .fails) return;

    const number = w.helper();
    const any = types.anyMistake(w).is.interface;
    const failure = w.program.failure.?;
    try w.print(") {{ .good => |good_{d}| ", .{number});
    try values.start(w, type_);
    try w.print(".{{ .good = good_{d} }}), .bad => |bad_{d}| ", .{ number, number });
    try values.start(w, type_);
    try w.print(".{{ .bad = ", .{});
    try interfaces.beginInto(w, any, failure);
    try types.write(w, failure);
    try w.print("{{ .message = bad_{d} }}", .{number});
    try interfaces.endInto(w, any, failure);
    try w.print(" }}) }})", .{});
}

pub fn functionName(w: *Writer, function: *const Function) Error!void {
    const owner = function.owner orelse return w.name(function.name, function.id);
    const declared = switch (owner.is) {
        inline .structure, .enumeration, .thing, .kind => |declared| declared.declared.name.text,
        else => "core",
    };
    try w.name(try std.fmt.allocPrint(w.arena, "{s}_{s}", .{ declared, function.name }), function.id);
}

/// The function that says what every case of an enum has.
pub fn caseFieldName(w: *Writer, enumeration: *const program.Enum, index: usize) Error!void {
    try w.name(try std.fmt.allocPrint(w.arena, "{s}_{s}", .{ enumeration.declared.name.text, enumeration.has[index].name }), enumeration.id);
}

/// A function with a name that is handed to somebody.
pub fn asValue(w: *Writer, function: *const Function, type_: *const Type) Error!void {
    const number = w.helper();
    try values.start(w, type_);
    try w.print(".{{ .call = struct {{ fn call_{d}(_: ?*const anyopaque, given_{d}: ", .{ number, number });
    try types.given(w, type_.is.function.receives);
    try w.print(") ", .{});
    try types.write(w, function.gives);
    try w.print(" {{ _ = &given_{d}; return ", .{number});
    try passOn(w, function, "given_{d}[{d}]", .{number}, null);
    try w.print("; }} }}.call_{d} }})", .{number});
}

/// A function without a name, and copies of what it uses from around it.
pub fn inner(w: *Writer, function: @FieldType(Expr.Is, "function"), type_: *const Type) Error!void {
    const number = w.helper();
    const gives = type_.is.function.gives;
    try w.print("(made_{d}: {{ const Uses_{d} = struct {{ ", .{ number, number });
    for (function.uses) |used| {
        try w.name(used.name, used.id);
        try w.print(": ", .{});
        try types.write(w, used.type);
        try w.print(", ", .{});
    }

    try w.print("fn call_{d}(from_{d}: ?*const anyopaque, given_{d}: ", .{ number, number, number });
    try types.given(w, type_.is.function.receives);
    try w.print(") ", .{});
    try types.write(w, gives);
    try w.print(" {{\n_ = &given_{d};\n", .{number});
    const uses_something = function.uses.len > 0;
    if (uses_something) try w.print("const uses_{d}: *const @This() = @ptrCast(@alignCast(from_{d}.?));\n", .{ number, number }) else try w.print("_ = from_{d};\n", .{number});
    for (function.receives, 0..) |local, i| {
        try w.print("const ", .{});
        try w.name(local.name, local.id);
        try w.print(" = given_{d}[{d}]; _ = &", .{ number, i });
        try w.name(local.name, local.id);
        try w.print(";\n", .{});
    }

    const outside = w.place;
    w.place = .{ .function = outside.function, .gives = gives, .inner = .{ .number = number, .uses = function.uses }, .in_core = outside.in_core };
    try statements.body(w, function.body, gives);
    w.place = outside;

    try w.print("}} }}; break :made_{d} ", .{number});
    try values.start(w, type_);
    try w.print(".{{ ", .{});
    if (uses_something) {
        try w.print(".uses = core.Hidden.of(Uses_{d}{{ ", .{number});
        for (function.uses) |used| {
            const value: Expr = .{ .type = used.type, .is = .{ .local = used } };
            try w.print(".", .{});
            try w.name(used.name, used.id);
            try w.print(" = ", .{});
            try values.kept(w, &value);
            try w.print(", ", .{});
        }
        try w.print("}}), ", .{});
    }
    try w.print(".call = Uses_{d}.call_{d} }}); }})", .{ number, number });
}
