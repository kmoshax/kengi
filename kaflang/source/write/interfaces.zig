//! A value behind an interface is a pointer to it, and a table of functions for its type.
const std = @import("std");
const calls = @import("calls.zig");
const homes = @import("homes.zig");
const lines = @import("lines.zig");
const program = @import("../check/program.zig");
const types = @import("types.zig");
const values = @import("values.zig");
const Error = @import("writer.zig").Error;
const Expr = @import("../check/code.zig").Expr;
const Interface = program.Interface;
const Type = @import("../check/types.zig").Type;
const Writer = @import("writer.zig").Writer;

pub fn declare(w: *Writer, interface: *const Interface) Error!void {
    try lines.leave(w);
    try w.print("\nconst ", .{});
    try types.write(w, interface.type);
    try w.print(" = struct {{\nhidden: core.Hidden,\ntable: *const Table,\npub const is_interface = true;\n", .{});

    try w.print("const Table = struct {{\nshow: core.Show,\n", .{});
    for (interface.promises, 0..) |promise, i| {
        try w.print("ask_{d}: *const fn (", .{i});
        try receives(w, promise);
        try w.print(") ", .{});
        try types.write(w, promise.gives);
        try w.print(",\n", .{});
    }
    try w.print("}};\n}};\n", .{});

    for (interface.answers.items, 0..) |answer, i| try table(w, interface, answer, i);
}

fn receives(w: *Writer, promise: Interface.Promise) Error!void {
    try w.print("value: *const anyopaque", .{});
    for (promise.receives, 0..) |type_, i| {
        try w.print(", given_{d}: ", .{i});
        try types.write(w, type_);
    }
}

fn table(w: *Writer, interface: *const Interface, answer: Interface.Answer, index: usize) Error!void {
    try w.print("\nconst table_{d}_{d}: ", .{ interface.id, index });
    try types.write(w, interface.type);
    try w.print(".Table = .{{\n.show = core.showing(", .{});
    try types.write(w, answer.type);
    try w.print("),\n", .{});

    for (interface.promises, answer.parts, 0..) |promise, part, i| {
        try w.print(".ask_{d} = struct {{ fn ask(", .{i});
        try receives(w, promise);
        try w.print(") ", .{});
        try types.write(w, promise.gives);
        try w.print(" {{\nconst self: *const ", .{});
        try types.write(w, answer.type);
        try w.print(" = @ptrCast(@alignCast(value));\nreturn ", .{});
        switch (part) {
            .field => |field| {
                const answering = answer.type.is.structure.fields[field];
                try w.print("core.copy(self.", .{});
                try w.field(answering.name);
                try w.print("{s})", .{if (answering.deep) ".seen().*" else ""});
            },
            .case_field => |field| {
                try calls.caseFieldName(w, answer.type.is.enumeration, field);
                try w.print("(self.*)", .{});
            },
            .function => |function| try calls.passOn(w, function, .{ .self = "self.*", .whose = .somebody_elses }),
        }
        try w.print(";\n}} }}.ask,\n", .{});
    }
    try w.print("}};\n", .{});
}

fn tableOf(w: *Writer, interface: *const Interface, type_: *const Type) Error!void {
    for (interface.answers.items, 0..) |answer, i| {
        if (answer.type == type_) return w.print("&table_{d}_{d}", .{ interface.id, i });
    }
    unreachable;
}

pub fn into(w: *Writer, interface: *const Interface, value: *const Expr) Error!void {
    try beginInto(w, interface, value.type);
    try values.kept(w, value);
    try endInto(w, interface, value.type);
}

/// What follows is a value of `type_`.
pub fn beginInto(w: *Writer, interface: *const Interface, type_: *const Type) Error!void {
    try values.start(w, interface.type);
    try w.print(".{{ .hidden = core.Hidden.of(", .{});
    try values.start(w, type_);
}

pub fn endInto(w: *Writer, interface: *const Interface, type_: *const Type) Error!void {
    try w.print(")), .table = ", .{});
    try tableOf(w, interface, type_);
    try w.print(" }})", .{});
}

/// `shape as? Circle`
pub fn back(w: *Writer, value: *const Expr, to: *const Type) Error!void {
    try w.print("core.back(", .{});
    try types.write(w, to);
    try w.print(", ", .{});
    try values.write(w, value);
    try w.print(", ", .{});
    try tableOf(w, value.type.is.interface, to);
    try w.print(")", .{});
}

pub fn ask(w: *Writer, asked: @FieldType(Expr.Is, "ask"), whole: *const Expr) Error!void {
    const home = try homes.open(w, whole, try values.operandsBehind(w, .{ .value = asked.of }, asked.values, .seen));
    const number = w.helper();
    try w.print("(asked_{d}: {{ const of_{d} = ", .{ number, number });
    try values.write(w, asked.of);
    const who = if (asked.of.type.is == .kind) "at" else "hidden.value.?";
    try w.print("; break :asked_{d} of_{d}.table.ask_{d}(of_{d}.{s}, ", .{ number, number, asked.promise, number, who });
    try values.several(w, asked.values, values.write);
    try w.print("); }})", .{});
    try homes.close(w, home);
}
