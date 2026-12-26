//! Things, kinds and what is sent to them. A thing is known by its place, and a kind has a table for each of its things.
const std = @import("std");
const code = @import("../check/code.zig");
const program = @import("../check/program.zig");
const calls = @import("calls.zig");
const homes = @import("homes.zig");
const lines = @import("lines.zig");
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
    try w.print(" = ", .{});
    try keeper(w, kind);
    try w.print(".Any(struct {{\npub const Table = struct {{\nname: []const u8,\n", .{});
    for (kind.promises) |promise| {
        const may_be_missing = promise.gives.is == .nothing;
        try w.print("on_{s}: {s}*const fn (", .{ promise.name, if (may_be_missing) "?" else "" });
        try receives(w, kind, promise.receives);
        try gives(w, promise.gives);
        try w.print(",\n", .{});
    }
    for (kind.offers, 0..) |offer, i| if (!offer.isNative()) {
        try w.print("ask_{d}: *const fn (", .{i});
        try asked(w, kind, offer);
        try w.print(",\n", .{});
    };

    try w.print("}};\npub const things = .{{ ", .{});
    for (kind.things.items) |thing| {
        try types.write(w, thing.type);
        try w.print(", ", .{});
    }
    try w.print("}};\n}});\n", .{});
}

/// A library in Zig finds its kinds at `@import("root").kinds`.
pub fn nativeKinds(w: *Writer) Error!void {
    try w.print("\npub const kinds = struct {{\n", .{});
    for (w.program.kinds.items) |kind| if (kind.declared.native) {
        try w.print("pub const ", .{});
        try w.field(kind.declared.name.text);
        try w.print(" = ", .{});
        try types.write(w, kind.type);
        try w.print(";\n", .{});
    };
    try w.print("}};\n", .{});
}

/// The library that keeps the things of a kind.
fn keeper(w: *Writer, kind: *const Kind) Error!void {
    if (kind.declared.native) try w.library(kind.scope.module) else try w.print("core", .{});
}

fn receives(w: *Writer, kind: *const Kind, fields: []const program.Field) Error!void {
    try w.print("at: ", .{});
    try keeper(w, kind);
    try w.print(".At", .{});
    for (fields, 0..) |field, i| {
        try w.print(", given_{d}: ", .{i});
        try types.write(w, field.type);
    }
}

fn asked(w: *Writer, kind: *const Kind, offer: Kind.Offer) Error!void {
    try receives(w, kind, &.{});
    for (offer.promise.receives, 0..) |type_, i| {
        try w.print(", given_{d}: ", .{i});
        try types.write(w, type_);
    }
    try gives(w, offer.promise.gives);
}

fn gives(w: *Writer, type_: *const Type) Error!void {
    try w.print(") ", .{});
    try types.write(w, type_);
}

/// How this thing does what every one of its kind can do.
fn table(w: *Writer, thing: *const Thing) Error!void {
    const kind = thing.kind;
    try w.print("pub const table: Kind.Table = .{{\n.name = name,\n", .{});
    for (kind.promises) |promise| {
        try w.print(".on_{s} = ", .{promise.name});
        if (thing.handler(promise.name)) |handler| {
            try w.print("&", .{});
            try handlerName(w, handler);
        } else try w.print("null", .{});
        try w.print(",\n", .{});
    }
    for (kind.offers, thing.answers, 0..) |offer, answer, i| if (!offer.isNative()) {
        try w.print(".ask_{d} = &struct {{ fn ask(", .{i});
        try asked(w, kind, offer);
        try w.print(" {{ return ", .{});
        const self = if (answer == null) ".{ .at = at, .table = &table }" else ".{ .at = at }";
        try calls.passOn(w, answer orelse offer.usual.?, .{ .self = self, .whose = .somebody_elses });
        try w.print("; }} }}.ask,\n", .{});
    };
    try w.print("}};\n", .{});
}

pub fn declareThing(w: *Writer, thing: *const Thing) Error!void {
    try w.print("\nconst ", .{});
    try types.write(w, thing.type);
    try w.print(" = ", .{});
    try keeper(w, thing.kind);
    try w.print(".Thing(struct {{\npub const name = \"{f}\";\npub const Kind = ", .{std.zig.fmtString(thing.name)});
    try types.write(w, thing.kind.type);
    try w.print(";\npub const Data = ", .{});
    try types.write(w, thing.fields.type);
    try w.print(";\n", .{});
    try settings(w, thing);
    try beginning(w, thing);
    try lines.leave(w);
    try table(w, thing);
    try w.print("}});\n", .{});
    try lines.leave(w);
    for (thing.handlers) |handler| try handlerFunction(w, thing, handler);
}

/// `max: 64`
fn settings(w: *Writer, thing: *const Thing) Error!void {
    try w.print("pub const settings = .{{ ", .{});
    for (thing.kind.settings, thing.settings) |setting, value| {
        try w.print(".", .{});
        try w.field(setting.name);
        try w.print(" = ", .{});
        try values.start(w, setting.type);
        try values.write(w, value);
        try w.print("), ", .{});
    }
    try w.print("}};\n", .{});
}

/// What it holds when nobody gives it anything. Missing when it needs something.
fn beginning(w: *Writer, thing: *const Thing) Error!void {
    const fields = thing.fields.fields;
    const defaults = try w.arena.alloc(*const Expr, fields.len);
    for (fields, defaults) |field, *default| default.* = field.default orelse return;
    try w.print("pub fn begin() Data {{\nreturn ", .{});
    try values.kept(w, &.{ .type = thing.fields.type, .is = .{ .make = defaults } });
    try w.print(";\n}}\n", .{});
}

/// Finds the one that answers in this state, and for these values.
fn handlerFunction(w: *Writer, thing: *const Thing, handler: *const Handler) Error!void {
    try w.print("\nfn ", .{});
    try handlerName(w, handler);
    try w.print("(", .{});
    try receives(w, thing.kind, handler.receives);
    try gives(w, handler.gives);
    try w.print(" {{\nconst self: ", .{});
    try types.write(w, thing.type);
    try w.print(" = .{{ .at = at }};\n", .{});
    for (handler.answers.items) |answer| {
        const is_always = try condition(w, thing, answer);
        try calls.handOver(w, answer.function, .{ .self = "self", .whose = .ours });
        try w.print("\n", .{});
        if (is_always) return w.print("}}\n", .{});
    }
    if (handler.gives.is != .nothing) return w.print("unreachable;\n}}\n", .{});

    for (handler.receives, 0..) |field, i| if (field.type.holdsMemory()) {
        try w.print("core.discard(given_{d});\n", .{i});
    };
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
        try w.print("if (", .{});
        try values.isSame(w, "given_{d}", .{i}, value);
        try w.print(") ", .{});
        is_always = false;
    }
    return is_always;
}

fn handlerName(w: *Writer, handler: *const Handler) Error!void {
    try w.name(try std.fmt.allocPrint(w.arena, "on_{s}", .{handler.name}), handler.id);
}

/// `Player.all`
pub fn everyone(w: *Writer, item: *const Type) Error!void {
    try types.write(w, item);
    try w.print(".all()", .{});
}

/// A thing as any of its kind.
pub fn into(w: *Writer, value: *const Expr) Error!void {
    try types.write(w, value.type.is.thing.kind.type);
    try w.print("{{ .at = ", .{});
    try at(w, value);
    try w.print(", .table = ", .{});
    try types.write(w, value.type);
    try w.print(".table }}", .{});
}

/// `entity as? Player`
pub fn back(w: *Writer, value: *const Expr, to: *const Type) Error!void {
    try w.print("(", .{});
    try values.write(w, value);
    try w.print(").known(", .{});
    try types.write(w, to);
    try w.print(")", .{});
}

pub fn remove(w: *Writer, value: *const Expr) Error!void {
    try at(w, value);
    try w.print(".remove()", .{});
}

fn at(w: *Writer, value: *const Expr) Error!void {
    try w.print("(", .{});
    try values.write(w, value);
    try w.print(").at", .{});
}

/// `wait (a(), b())`
pub fn together(w: *Writer, whole: *const Expr, functions: []const *const Expr) Error!void {
    const home = try homes.open(w, whole, try values.operandsOf(w, functions, .seen));
    try w.print("core.allGood(", .{});
    try types.write(w, whole.type);
    try w.print(", core.together(.{{ ", .{});
    try values.several(w, functions, values.write);
    try w.print(" }}))", .{});
    try homes.close(w, home);
}

/// `send` and `wait` are written alike.
pub fn reach(w: *Writer, comptime how: enum { send, wait }, message: code.Message) Error!void {
    const home = try homes.open(w, null, try values.operandsBehind(w, .{ .value = message.to }, message.values, .kept));
    const number = w.helper();
    try w.print("(reached_{d}: {{ const to_{d} = ", .{ number, number });
    try values.write(w, message.to);
    try w.print("; break :reached_{d} ", .{number});
    switch (how) {
        .send => try w.print("core.send(to_{d}.at, ", .{number}),
        .wait => try w.print("to_{d}.at.wait(", .{number}),
    }
    switch (message.handler) {
        .own => |handler| {
            try w.print("&", .{});
            try handlerName(w, handler);
        },
        .promise => |index| try w.print("to_{d}.table.on_{s}", .{ number, message.to.type.is.kind.promises[index].name }),
    }
    // They belong to whoever receives them.
    try w.print(", .{{ ", .{});
    try values.several(w, message.values, values.kept);
    try w.print(" }}); }})", .{});
    try homes.close(w, home);
}
