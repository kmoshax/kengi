//! Functions as Zig sees them: how they are named, called, and handed around.
const std = @import("std");
const code = @import("../check/code.zig");
const generics = @import("../check/generics.zig");
const homes = @import("homes.zig");
const interfaces = @import("interfaces.zig");
const lines = @import("lines.zig");
const program = @import("../check/program.zig");
const statements = @import("statements.zig");
const types = @import("types.zig");
const values = @import("values.zig");
const Error = @import("writer.zig").Error;
const Expr = code.Expr;
const Function = program.Function;
const Local = program.Local;
const Type = @import("../check/types.zig").Type;
const Writer = @import("writer.zig").Writer;

const Call = @FieldType(Expr.Is, "call");

pub fn write(w: *Writer, call: Call, value: *const Expr, want: values.Want) Error!void {
    const given = try operands(w, call);
    const home = try homes.open(w, value, given);
    const may_be_part = mayGivePart(call.function) and (want == .kept or home != null or value.type.is == .fails);
    if (may_be_part) try w.print("core.owned(", .{});
    try begin(w, call.function);
    for (given) |operand| {
        try homes.write(w, operand);
        try w.print(", ", .{});
    }
    try end(w, call.function, value.type);
    if (may_be_part) try w.print(")", .{});
    try homes.close(w, home);
}

/// What is written in Zig may give a part of what it only looks at.
pub fn mayGivePart(function: *const Function) bool {
    return function.native and !function.changes_self and function.gives.holdsMemory();
}

pub fn operands(w: *Writer, call: Call) Error![]const homes.Operand {
    const function = call.function;
    var all: std.ArrayList(homes.Operand) = .empty;
    if (call.self) |self| {
        const is_lent = function.changes_self and !self.type.isThing();
        const how: homes.Operand.How = if (is_lent) .lent else if (function.native) .seen else howGiven(w, function.self.?);
        try all.append(w.arena, .{ .value = self, .how = how });
    }
    for (call.values, 0..) |value, i| try all.append(w.arena, switch (value.is) {
        .lend => |place| .{ .value = place, .how = .lent },
        // Native code that changes something owns what it is given.
        else => .{ .value = value, .how = if (!function.native) howGiven(w, function.receives[i].local) else if (function.changes_self) .kept else .seen },
    });
    return all.items;
}

fn howGiven(w: *const Writer, receiver: *const Local) homes.Operand.How {
    const kept = w.kept.get(receiver) orelse return .seen;
    return if (kept == .surely) .kept else .held;
}

/// Names of what somebody else received: `given_0`, `given_1` and so on.
pub const Received = struct {
    self: []const u8 = "",
    beginning: []const u8 = "given_",
    whose: enum { somebody_elses, maybe_lent, ours },
};

/// Calls it with what somebody else received. What comes back shares nothing.
pub fn passOn(w: *Writer, function: *const Function, received: Received) Error!void {
    const may_be_part = mayGivePart(function);
    if (may_be_part) try w.print("core.owned(", .{});
    try begin(w, function);
    if (function.self) |self| try w.print("{s}({s}), ", .{ handing(w, self, received), received.self });
    for (function.receives, 0..) |each, i| {
        try w.print("{s}({s}{d}), ", .{ handing(w, each.local, received), received.beginning, i });
    }
    try end(w, function, function.gives);
    if (may_be_part) try w.print(")", .{});
}

/// What has to be done to it on the way.
fn handing(w: *const Writer, receiver: *const Local, received: Received) []const u8 {
    const kept = w.kept.get(receiver) orelse return "";
    return switch (received.whose) {
        .somebody_elses => if (kept == .surely) "core.copy" else "core.lent",
        .maybe_lent => if (kept == .surely) "core.owned" else "",
        .ours => "",
    };
}

/// The same for what nobody else drops: the function has it, or it goes when that is done.
pub fn handOver(w: *Writer, function: *const Function, received: Received) Error!void {
    try w.print("{{\n", .{});
    for (function.receives, 0..) |each, i| {
        const stays_here = each.local.type.holdsMemory() and !w.kept.contains(each.local);
        if (stays_here) try w.print("defer core.discard({s}{d});\n", .{ received.beginning, i });
    }
    try w.print("return ", .{});
    try passOn(w, function, received);
    try w.print(";\n}}", .{});
}

/// Up to the opening bracket.
pub fn begin(w: *Writer, function: *const Function) Error!void {
    if (!function.native) {
        try functionName(w, function);
        return w.print("(", .{});
    }

    if (saysInWords(function)) try w.print("(switch (", .{});
    if (function.owner) |owner| {
        try types.home(w, owner);
    } else try w.library(function.scope.module);
    try w.print(".", .{});
    try w.field(function.name);
    try w.print("(", .{});
    try onlyWanted(w, function);
}

/// Zig cannot see from the values what these types are, so it is told.
fn onlyWanted(w: *Writer, function: *const Function) Error!void {
    if (function.declared != .function) return;
    const declared = function.declared.function;
    const given = function.scope.given;
    for (declared.generics, given[given.len - declared.generics.len ..]) |generic, each| {
        if (each.is != .type or !generics.isOnlyWanted(declared, generic)) continue;
        try types.write(w, each.is.type);
        try w.print(", ", .{});
    }
}

/// Native code says what went wrong in words. What was lent to it says it by itself.
fn saysInWords(function: *const Function) bool {
    return function.native and function.gives.is == .fails and function.through == null;
}

/// The words become a `Failure`.
pub fn end(w: *Writer, function: *const Function, type_: *const Type) Error!void {
    try w.print(")", .{});
    if (!saysInWords(function)) return;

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
    try w.print(" {{\n_ = &given_{d};\n", .{number});
    for (0..function.receives.len) |i| try w.print("const given_{d}_{d} = given_{d}[{d}];\n", .{ number, i, number, i });
    const beginning = try std.fmt.allocPrint(w.arena, "given_{d}_", .{number});
    try handOver(w, function, .{ .beginning = beginning, .whose = .maybe_lent });
    try w.print("\n}} }}.call_{d} }})", .{number});
}

/// A function without a name, and copies of what it uses from around it.
pub fn inner(w: *Writer, function: Expr.Inner, type_: *const Type) Error!void {
    const number = w.helper();
    try w.print("(made_{d}: {{ ", .{number});
    try declare(w, function, type_, number);
    try w.print("break :made_{d} ", .{number});
    try values.start(w, type_);
    try w.print(".{{ ", .{});
    if (function.uses.len > 0) {
        try w.print(".uses = core.Hidden.of(Uses_{d}{{ ", .{number});
        for (function.uses) |used| {
            try fieldFor(w, used);
            try values.kept(w, &.{ .type = used.type, .is = .{ .local = used } });
            try w.print(", ", .{});
        }
        try w.print("}}), ", .{});
    }
    try w.print(".call = Uses_{d}.call_{d} }}); }})", .{ number, number });
}

/// The same for one that is only lent. It looks at what is around it, so that has to stay until whoever calls it is done:
/// this is written into the block around that call. Gives the number of `at_7`.
pub fn lentInner(w: *Writer, function: Expr.Inner, type_: *const Type) Error!usize {
    const number = w.helper();
    try declare(w, function, type_, number);
    try w.print("const looks_{d}: Uses_{d} = .{{ ", .{ number, number });
    for (function.uses) |used| {
        try fieldFor(w, used);
        try w.print("@constCast(&", .{});
        try values.place(w, &.{ .type = used.type, .is = .{ .local = used } });
        try w.print("), ", .{});
    }
    try w.print("}}; const at_{d} = ", .{number});
    try values.start(w, type_);
    try w.print(".{{ .uses = .{{ .value = &looks_{d}, .is_lent = true }}, .call = Uses_{d}.call_{d} }}); ", .{ number, number, number });
    return number;
}

fn fieldFor(w: *Writer, used: *const Local) Error!void {
    try w.print(".", .{});
    try w.name(used.name, used.id);
    try w.print(" = ", .{});
}

/// What it does, in a struct of what it uses.
fn declare(w: *Writer, function: Expr.Inner, type_: *const Type, number: usize) Error!void {
    const gives = type_.is.function.gives;
    try w.print("const Uses_{d} = struct {{ ", .{number});
    for (function.uses) |used| {
        try w.name(used.name, used.id);
        try w.print(": {s}", .{if (function.is_lent) "*" else ""});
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
        try w.print("const shared_{d} = given_{d}[{d}];\n", .{ local.id, number, i });
        try statements.settle(w, local, .given);
    }

    const outside = w.place;
    const line = w.line;
    w.place = .{ .function = outside.function, .gives = gives, .inner = .{ .number = number, .uses = function.uses, .is_lent = function.is_lent }, .in_core = outside.in_core };
    try statements.body(w, function.body, gives);
    w.place = outside;

    try w.print("}} }}; ", .{});
    try lines.comeBack(w, line);
}
