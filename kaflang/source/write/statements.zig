//! What functions do, line by line, in Zig.
const std = @import("std");
const borrowing = @import("borrowing.zig");
const code = @import("../check/code.zig");
const things = @import("things.zig");
const types = @import("types.zig");
const values = @import("values.zig");
const Error = @import("writer.zig").Error;
const Expr = code.Expr;
const Local = @import("../check/program.zig").Local;
const Type = @import("../check/types.zig").Type;
const Writer = @import("writer.zig").Writer;

/// Everything between the braces of a function.
pub fn body(w: *Writer, block: code.Block, gives: *const Type) Error!void {
    try all(w, block.statements);
    if (block.value) |value| {
        const is_done = value.type.is == .never or value.type.is == .nothing;
        if (!is_done) return finish(w, .{ .@"return" = value });
        try do(w, value);
    }
    const ends_well = gives.is == .fails and !block.leaves;
    if (ends_well) try w.print("return .{{ .good = {{}} }};\n", .{});
}

fn all(w: *Writer, list: []const code.Statement) Error!void {
    for (list) |each| try write(w, each);
}

fn inBraces(w: *Writer, block: code.Block) Error!void {
    try w.print("{{\n", .{});
    try all(w, block.statements);
    try w.print("}}", .{});
}

/// What happens instead: it is worth something, or leaves.
pub fn valueOf(w: *Writer, block: code.Block, type_: *const Type) Error!void {
    const value = block.value orelse return inBraces(w, block);
    if (type_.is != .nothing or value.type.is == .never) return values.write(w, value);
    try w.print("{{ ", .{});
    try do(w, value);
    try w.print("}}", .{});
}

/// The same, after names that Zig already gave to something.
pub fn withUsed(w: *Writer, locals: []const *const Local, block: code.Block, type_: *const Type) Error!void {
    const number = w.helper();
    const has_worth = block.value != null and type_.is != .nothing and block.value.?.type.is != .never;
    if (has_worth) try w.print("worth_{d}: ", .{number});
    try w.print("{{\n", .{});
    for (locals) |local| try use(w, local);

    if (has_worth) {
        try w.print("break :worth_{d} ", .{number});
        try values.write(w, block.value.?);
        try w.print(";\n", .{});
    } else {
        try all(w, block.statements);
        if (block.value) |value| try do(w, value);
    }
    try w.print("}}", .{});
}

/// Zig refuses names that nobody uses, and kaflang does not.
fn use(w: *Writer, local: *const Local) Error!void {
    try w.print("_ = &", .{});
    try w.name(local.name, local.id);
    try w.print(";\n", .{});
}

fn do(w: *Writer, value: *const Expr) Error!void {
    const gives_something = value.type.is != .nothing and value.type.is != .never;
    if (gives_something) try w.print("_ = ", .{});
    try values.write(w, value);
    try w.print(";\n", .{});
}

fn write(w: *Writer, statement: code.Statement) Error!void {
    switch (statement) {
        .local => |local| try variables(w, local.locals, local.value),
        .change => |change| try changed(w, change.to, change.value),
        .do => |value| try do(w, value),
        .later => |value| {
            try w.print("defer {{ ", .{});
            try do(w, value);
            try w.print("}}\n", .{});
        },
        .choice => |choice| {
            try w.print("if ", .{});
            try condition(w, choice.condition, choice.then);
            try w.print(" else ", .{});
            try inBraces(w, choice.otherwise);
            try w.print("\n", .{});
        },
        .repeat => |repeat| {
            try w.print("while ", .{});
            try condition(w, repeat.condition, repeat.body);
            try w.print("\n", .{});
        },
        .count => |count| {
            const type_: Type = .{ .is = .{ .range = count.local.type }, .name = "" };
            const range: Expr = .{ .type = &type_, .is = .{ .range = count.range } };
            try counted(w, &range, count.local, count.body);
        },
        .each => |each| try goThrough(w, each),
        .leave => |leave_| try finish(w, leave_),
        .send => |message| {
            try things.reach(w, .send, message);
            try w.print(";\n", .{});
        },
    }
}

/// Always `var`: Zig would work out a `const` while compiling, and refuse what kaflang stops while running.
fn variables(w: *Writer, locals: []const *Local, value: *const Expr) Error!void {
    if (locals.len == 1) return variable(w, locals[0], value);

    const number = w.helper();
    try w.print("const parts_{d} = ", .{number});
    try values.kept(w, value);
    try w.print(";\n", .{});
    for (locals, 0..) |local, i| {
        try beginVariable(w, local);
        try w.print("parts_{d}[{d}];\n", .{ number, i });
        try use(w, local);
    }
}

fn variable(w: *Writer, local: *const Local, value: *const Expr) Error!void {
    try beginVariable(w, local);
    try values.kept(w, value);
    try w.print(";\n", .{});
    try use(w, local);
}

fn beginVariable(w: *Writer, local: *const Local) Error!void {
    try w.print("var ", .{});
    try w.name(local.name, local.id);
    try w.print(": ", .{});
    try types.write(w, local.type);
    try w.print(" = ", .{});
}

/// Also writes what is done then.
fn condition(w: *Writer, asked: code.Condition, then: code.Block) Error!void {
    try w.print("(", .{});
    try values.present(w, asked.value);
    try w.print(") ", .{});
    const local = asked.local orelse return inBraces(w, then);

    try w.print("|", .{});
    try captured(w, local);
    try w.print("| {{\n", .{});
    try settle(w, local);
    try all(w, then.statements);
    try w.print("}}", .{});
}

fn needsOwn(local: *const Local) bool {
    return local.disturbed and !local.lent;
}

pub fn captured(w: *Writer, local: *const Local) Error!void {
    if (needsOwn(local)) try w.print("shared_{d}", .{local.id}) else try w.name(local.name, local.id);
}

/// Gives a captured value its own memory, when what it comes from changes meanwhile.
pub fn settle(w: *Writer, local: *const Local) Error!void {
    if (needsOwn(local)) {
        try beginVariable(w, local);
        try w.print("core.copy(shared_{d});\n", .{local.id});
    }
    try use(w, local);
}

fn counted(w: *Writer, range: *const Expr, local: *const Local, inside: code.Block) Error!void {
    const number = w.helper();
    try w.print("{{\nvar range_{d} = ", .{number});
    try values.write(w, range);
    try w.print(".count();\nwhile (range_{d}.next()) |", .{number});
    try w.name(local.name, local.id);
    try w.print("| {{\n", .{});
    try use(w, local);
    try all(w, inside.statements);
    try w.print("}}\n}}\n", .{});
}

fn goThrough(w: *Writer, each: @FieldType(code.Statement, "each")) Error!void {
    const locals = each.locals;
    if (each.of.type.is == .range) return counted(w, each.of, locals[0], each.body);

    const number = w.helper();
    // What the loop goes through stays as it was at the beginning.
    const is_disturbed = locals[0].disturbed and !each.lent;
    if (each.of.type.is == .map) return throughMap(w, each, number, is_disturbed);

    try w.print("for (", .{});
    if (each.lent) try values.place(w, each.of) else try values.copiedIf(w, each.of, is_disturbed);
    const sign = if (each.lent) "*" else "";
    try w.print("{s}) |{s}", .{ if (each.of.type.is == .list) ".items" else if (each.lent) "[0..]" else "", sign });
    if (locals.len == 1) try w.name(locals[0].name, locals[0].id) else try w.print("item_{d}", .{number});
    try w.print("| {{\n", .{});

    if (locals.len > 1) for (locals, 0..) |local, i| {
        try w.print("const ", .{});
        try w.name(local.name, local.id);
        try w.print(" = {s}item_{d}[{d}];\n", .{ if (each.lent) "&" else "", number, i });
    };
    for (locals) |local| try use(w, local);
    try all(w, each.body.statements);
    try w.print("}}\n", .{});
}

fn throughMap(w: *Writer, each: @FieldType(code.Statement, "each"), number: usize, is_disturbed: bool) Error!void {
    try w.print("{{\nconst map_{d} = ", .{number});
    try values.copiedIf(w, each.of, is_disturbed);
    try w.print(";\nfor (map_{d}.keys(), map_{d}.held()) |", .{ number, number });
    for (each.locals, 0..) |local, i| {
        if (i > 0) try w.print(", ", .{});
        try w.name(local.name, local.id);
    }
    try w.print("| {{\n", .{});
    for (each.locals) |local| try use(w, local);
    try all(w, each.body.statements);
    try w.print("}}\n}}\n", .{});
}

/// Places first, then the value, then the change. So nothing is worked out twice or too late.
fn changed(w: *Writer, to: []const *const Expr, value: *const Expr) Error!void {
    const number = w.helper();
    try w.print("{{\n", .{});
    for (to) |place| try findPlace(w, place);

    const before = w.place.changed;
    w.place.changed = to[0];
    try w.print("const new_{d}: ", .{number});
    try types.write(w, value.type);
    try w.print(" = ", .{});
    try values.kept(w, value);
    try w.print(";\n", .{});
    w.place.changed = before;

    for (to, 0..) |place, i| {
        const is_whole_entry = place.is == .entry and place.is.entry.default == null;
        if (is_whole_entry) {
            try values.place(w, place.is.entry.of);
            try w.print(".set(", .{});
            try values.write(w, place.is.entry.key);
            try w.print(", ", .{});
        } else {
            try values.place(w, place);
            try w.print(" = ", .{});
        }
        try w.print("new_{d}", .{number});
        if (to.len > 1) try w.print("[{d}]", .{i});
        try w.print("{s};\n", .{if (is_whole_entry) ")" else ""});
    }
    try w.print("}}\n", .{});
    w.named.clearRetainingCapacity();
}

/// Gives a name to every index and key on the way.
fn findPlace(w: *Writer, place: *const Expr) Error!void {
    switch (place.is) {
        .field => |field| try findPlace(w, field.of),
        .item => |item| {
            try findPlace(w, item.of);
            try nameValue(w, item.at);
        },
        .entry => |entry| {
            try findPlace(w, entry.of);
            try nameValue(w, entry.key);
        },
        else => {},
    }
}

fn nameValue(w: *Writer, value: *const Expr) Error!void {
    if (value.is == .whole or value.is == .text) return;
    const number = w.helper();
    try w.print("const at_{d} = ", .{number});
    try values.write(w, value);
    try w.print(";\n", .{});
    try w.named.put(w.arena, value, number);
}

fn finish(w: *Writer, leave_: code.Leave) Error!void {
    try leave(w, leave_);
    try w.print(";\n", .{});
}

pub fn leave(w: *Writer, leave_: code.Leave) Error!void {
    const may_fail = w.place.gives != null and w.place.gives.?.is == .fails;
    switch (leave_) {
        .@"break" => try w.print("break", .{}),
        .@"continue" => try w.print("continue", .{}),
        .@"return" => |given| {
            try w.print("return{s}", .{if (may_fail) " .{ .good = " else ""});
            if (given) |value| {
                try w.print(" ", .{});
                try values.copiedIf(w, value, borrowing.needsCopyToLeave(value));
            } else if (may_fail) try w.print("{{}}", .{});
            if (may_fail) try w.print(" }}", .{});
        },
        .fail => |mistake| {
            try w.print("return .{{ .bad = ", .{});
            try values.kept(w, mistake);
            try w.print(" }}", .{});
        },
    }
}
