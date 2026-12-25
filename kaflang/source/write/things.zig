//! Things, kinds and what is sent to them. A thing is known by its place, and a kind has a table for each of its things.
const std = @import("std");
const code = @import("../check/code.zig");
const program = @import("../check/program.zig");
const calls = @import("calls.zig");
const types = @import("types.zig");
const values = @import("values.zig");
const Error = @import("writer.zig").Error;
const Expr = code.Expr;
const Handler = program.Handler;
const Kind = program.Kind;
const Thing = program.Thing;
const Type = @import("../check/types.zig").Type;
const Writer = @import("writer.zig").Writer;

pub fn declareKind(w: *Writer, kind: *const Kind) Error!void {
    try w.print("\nconst ", .{});
    try types.write(w, kind.type);
    try w.print(" = core.Any(struct {{\nname: []const u8,\n", .{});
    for (kind.promises, 0..) |promise, i| {
        try w.print("on_{d}: *const fn (", .{i});
        try receives(w, promise.receives);
        try w.print(") ", .{});
        try types.write(w, promise.gives);
        try w.print(",\n", .{});
    }
    try w.print("}});\n", .{});
    for (kind.things.items) |thing| try table(w, kind, thing);
}

fn table(w: *Writer, kind: *const Kind, thing: *const Thing) Error!void {
    try w.print("const ", .{});
    try tableName(w, kind, thing);
    try w.print(": ", .{});
    try types.write(w, kind.type);
    try w.print(".Table = .{{\n.name = \"{f}\",\n", .{std.zig.fmtString(thing.name)});
    for (kind.promises, 0..) |promise, i| {
        try w.print(".on_{d} = ", .{i});
        if (thing.handler(promise.name)) |handler| {
            try w.print("&", .{});
            try handlerName(w, handler);
        } else try nothingHappens(w, promise);
        try w.print(",\n", .{});
    }
    try w.print("}};\n", .{});
}

fn nothingHappens(w: *Writer, promise: Kind.Promise) Error!void {
    try w.print("&struct {{ fn nothing(_: core.At", .{});
    for (promise.receives) |field| {
        try w.print(", _: ", .{});
        try types.write(w, field.type);
    }
    try w.print(") void {{}} }}.nothing", .{});
}

fn tableName(w: *Writer, kind: *const Kind, thing: *const Thing) Error!void {
    try w.print("table_{d}_{d}", .{ kind.id, thing.id });
}

fn receives(w: *Writer, fields: []const program.Field) Error!void {
    try w.print("at: core.At", .{});
    for (fields, 0..) |field, i| {
        try w.print(", given_{d}: ", .{i});
        try types.write(w, field.type);
    }
}

pub fn declareThing(w: *Writer, thing: *const Thing) Error!void {
    try w.print("\nconst ", .{});
    try types.write(w, thing.type);
    try w.print(" = core.Thing(", .{});
    try types.write(w, thing.fields.type);
    try w.print(");\n", .{});
    for (thing.handlers) |handler| try handlerFunction(w, thing, handler);
}

/// Finds the one that answers in this state, and for these values.
fn handlerFunction(w: *Writer, thing: *const Thing, handler: *const Handler) Error!void {
    try w.print("\nfn ", .{});
    try handlerName(w, handler);
    try w.print("(", .{});
    try receives(w, handler.receives);
    try w.print(") ", .{});
    try types.write(w, handler.gives);
    try w.print(" {{\nconst self: ", .{});
    try types.write(w, thing.type);
    try w.print(" = .{{ .at = at }};\n", .{});

    for (handler.answers.items) |answer| {
        const is_always = try condition(w, thing, answer);
        try w.print("return ", .{});
        try calls.functionName(w, answer.function);
        try w.print("(self", .{});
        for (0..handler.receives.len) |i| try w.print(", given_{d}", .{i});
        try w.print(");\n", .{});
        if (is_always) return w.print("}}\n", .{});
    }
    if (handler.gives.is != .nothing) try w.print("unreachable;\n", .{});
    try w.print("}}\n", .{});
}

/// Whether there is none.
fn condition(w: *Writer, thing: *const Thing, answer: Handler.Answer) Error!bool {
    var is_always = true;
    if (answer.state) |index| {
        try w.print("if (self.held().state == .", .{});
        try w.field(thing.states().?.cases[index].name);
        try w.print(") ", .{});
        is_always = false;
    }
    for (answer.wanted, 0..) |wanted, i| {
        const value = wanted orelse continue;
        try w.print("if (core.equal(given_{d}, ", .{i});
        try values.write(w, value);
        try w.print(")) ", .{});
        is_always = false;
    }
    return is_always;
}

fn handlerName(w: *Writer, handler: *const Handler) Error!void {
    try w.name(try std.fmt.allocPrint(w.arena, "on_{s}", .{handler.name}), handler.id);
}

/// `Player.all`
pub fn everyone(w: *Writer, item: *const Type) Error!void {
    if (item.is == .thing) {
        try types.write(w, item);
        return w.print(".all()", .{});
    }
    try w.print("core.everyone(", .{});
    try types.write(w, item);
    try w.print(", .{{ ", .{});
    for (item.is.kind.things.items) |thing| {
        try w.print(".{{ ", .{});
        try types.write(w, thing.type);
        try w.print(", &", .{});
        try tableName(w, item.is.kind, thing);
        try w.print(" }}, ", .{});
    }
    try w.print("}})", .{});
}

/// A thing as any of its kind.
pub fn into(w: *Writer, kind: *const Kind, value: *const Expr) Error!void {
    try types.write(w, kind.type);
    try w.print("{{ .at = ", .{});
    try at(w, value);
    try w.print(", .table = &", .{});
    try tableName(w, kind, value.type.is.thing);
    try w.print(" }}", .{});
}

/// `entity as? Player`
pub fn back(w: *Writer, value: *const Expr, to: *const Type) Error!void {
    try w.print("core.known(", .{});
    try types.write(w, to);
    try w.print(", ", .{});
    try values.write(w, value);
    try w.print(", &", .{});
    try tableName(w, value.type.is.kind, to.is.thing);
    try w.print(")", .{});
}

pub fn remove(w: *Writer, value: *const Expr) Error!void {
    try w.print("core.remove(", .{});
    try at(w, value);
    try w.print(")", .{});
}

fn at(w: *Writer, value: *const Expr) Error!void {
    try w.print("(", .{});
    try values.write(w, value);
    try w.print(").at", .{});
}

/// `send` and `wait` are written alike.
pub fn reach(w: *Writer, comptime how: enum { send, wait }, message: code.Message) Error!void {
    const how_name = @tagName(how);
    switch (message.handler) {
        .own => |handler| {
            try w.print("core." ++ how_name ++ "(&", .{});
            try handlerName(w, handler);
            try w.print(", ", .{});
            try at(w, message.to);
            try given(w, message.values);
        },
        .promise => |index| {
            const number = w.helper();
            try w.print("(reached_{d}: {{ const to_{d} = ", .{ number, number });
            try values.write(w, message.to);
            try w.print("; break :reached_{d} core." ++ how_name ++ "(to_{d}.table.on_{d}, to_{d}.at", .{ number, number, index, number });
            try given(w, message.values);
            try w.print("; }})", .{});
        },
    }
}

/// Whoever receives it may change what it came from.
fn given(w: *Writer, list: []const *const Expr) Error!void {
    try w.print(", .{{ ", .{});
    try values.several(w, list, values.kept);
    try w.print(" }})", .{});
}
