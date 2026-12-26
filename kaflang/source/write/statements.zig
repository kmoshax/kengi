//! What functions do, line by line, in Zig.
const std = @import("std");
const borrowing = @import("borrowing.zig");
const code = @import("../check/code.zig");
const homes = @import("homes.zig");
const last_uses = @import("last_uses.zig");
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
pub fn valueOf(w: *Writer, block: code.Block, type_: *const Type, want: values.Want) Error!void {
    const value = block.value orelse return inBraces(w, block);
    if (type_.is != .nothing or value.type.is == .never) return values.wanted(w, value, want);
    try w.print("{{ ", .{});
    try do(w, value);
    try w.print("}}", .{});
}

/// What has to be done first.
const Beginning = union(enum) {
    /// Zig gave names to parts of something that stays where it is.
    show: []const *const Local,
    /// Zig gave a name to something that has no owner yet.
    own: *const Local,
    /// The number of a mistake that nobody asks for.
    forget: usize,
};

/// The same, after names that Zig already gave to something.
pub fn withUsed(w: *Writer, locals: []const *const Local, block: code.Block, type_: *const Type, want: values.Want) Error!void {
    try valueAfter(w, .{ .show = locals }, block, type_, want);
}

pub fn withOwn(w: *Writer, local: *const Local, block: code.Block, type_: *const Type) Error!void {
    try valueAfter(w, .{ .own = local }, block, type_, .kept);
}

pub fn withoutMistake(w: *Writer, number: usize, block: code.Block, type_: *const Type) Error!void {
    try valueAfter(w, .{ .forget = number }, block, type_, .kept);
}

fn valueAfter(w: *Writer, first: Beginning, block: code.Block, type_: *const Type, want: values.Want) Error!void {
    const number = w.helper();
    const has_worth = block.value != null and type_.is != .nothing and block.value.?.type.is != .never;
    if (has_worth) try w.print("worth_{d}: ", .{number});
    try w.print("{{\n", .{});
    switch (first) {
        .show => |locals| for (locals) |local| try use(w, local),
        .own => |local| try settle(w, local, .moved),
        .forget => |mistake| try w.print("core.discard(bad_{d});\n", .{mistake}),
    }

    if (has_worth) {
        try w.print("break :worth_{d} ", .{number});
        try values.wanted(w, block.value.?, want);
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

/// It goes at the end of the block that it was made in.
fn own(w: *Writer, local: *const Local, owned: Writer.Owned) Error!void {
    if (!local.type.holdsMemory()) return use(w, local);
    try w.owned.put(w.arena, local, owned);
    try w.print("defer core.drop(&", .{});
    try w.name(local.name, local.id);
    try w.print(");\n", .{});
}

fn do(w: *Writer, value: *const Expr) Error!void {
    if (borrowing.ownerOf(w, value) == .receiver) {
        try w.print("core.discard(", .{});
        try values.held(w, value);
        return w.print(");\n", .{});
    }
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
        .count => |count| try counted(w, count.range, count.local, count.body),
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
        try own(w, local, .surely);
    }
}

fn variable(w: *Writer, local: *const Local, value: *const Expr) Error!void {
    try beginVariable(w, local);
    try values.kept(w, value);
    try w.print(";\n", .{});
    try own(w, local, .surely);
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
    if (asked.local) |local| if (local.lent) {
        try w.print("(", .{});
        try values.placeThere(w, asked.value);
        try w.name(local.name, local.id);
        try w.print("| {{\n", .{});
        try use(w, local);
        try all(w, then.statements);
        return w.print("}}", .{});
    };

    // What the name shows would change under it, so it gets its own. That is no copy when nobody else needs it, as in `at = node.next`.
    const needs_own = if (asked.local) |local| howToShow(local) != .shown or borrowing.ownerOf(w, asked.value) == .receiver else false;
    try w.print("(", .{});
    try values.present(w, asked.value, if (needs_own) .kept else .seen);
    try w.print(") ", .{});
    const local = asked.local orelse return inBraces(w, then);

    const how: Settled = if (needs_own) .moved else .shown;
    try w.print("|", .{});
    try captured(w, local, how);
    try w.print("| {{\n", .{});
    try settle(w, local, how);
    try all(w, then.statements);
    try w.print("}}", .{});
}

/// How a name of kaflang gets what Zig found.
pub const Settled = enum {
    /// It stays where it is.
    shown,
    /// What it comes from changes meanwhile.
    copied,
    /// It had no owner before.
    moved,
    /// Whoever gave it does not drop it, but may have lent it.
    given,
};

pub fn howToShow(local: *const Local) Settled {
    return if (local.disturbed and !local.lent) .copied else .shown;
}

pub fn captured(w: *Writer, local: *const Local, how: Settled) Error!void {
    if (how == .shown) try w.name(local.name, local.id) else try w.print("shared_{d}", .{local.id});
}

pub fn settle(w: *Writer, local: *const Local, how: Settled) Error!void {
    if (how == .shown) return use(w, local);
    try beginVariable(w, local);
    try w.print("{s}(shared_{d});\n", .{ if (how == .copied) "core.copy" else "", local.id });
    try own(w, local, if (how == .given) .maybe else .surely);
}

/// As somebody would write it in Zig, because that is what the optimizer understands best and what is quickest without one.
fn counted(w: *Writer, range: code.Range, local: *const Local, inside: code.Block) Error!void {
    const number = w.helper();
    try w.print("{{\n", .{});
    for ([_][]const u8{ "var at", "const to" }, [_]*const Expr{ range.from, range.to }) |name, end| {
        try w.print("{s}_{d}: ", .{ name, number });
        try types.write(w, local.type);
        try w.print(" = ", .{});
        try values.write(w, end);
        try w.print(";\n", .{});
    }
    if (range.reached) {
        try w.print("var goes_on_{0d} = at_{0d} <= to_{0d};\nwhile (goes_on_{0d}) : (goes_on_{0d} = core.goOn(&at_{0d}, to_{0d})) {{\n", .{number});
    } else {
        try w.print("while (at_{0d} < to_{0d}) : (at_{0d} += 1) {{\n", .{number});
    }
    try w.print("const ", .{});
    try w.name(local.name, local.id);
    try w.print(" = at_{d};\n", .{number});
    try use(w, local);
    try all(w, inside.statements);
    try w.print("}}\n}}\n", .{});
}

fn throughRange(w: *Writer, range: *const Expr, local: *const Local, inside: code.Block) Error!void {
    const number = w.helper();
    try w.print("{{\nvar range_{d} = ", .{number});
    try values.write(w, range);
    try w.print(".each();\nwhile (range_{d}.next()) |", .{number});
    try w.name(local.name, local.id);
    try w.print("| {{\n", .{});
    try use(w, local);
    try all(w, inside.statements);
    try w.print("}}\n}}\n", .{});
}

const Each = @FieldType(code.Statement, "each");

fn goThrough(w: *Writer, each: Each) Error!void {
    if (each.of.type.is == .range) return throughRange(w, each.of, each.locals[0], each.body);
    if (each.of.type.is == .map or (each.locals.len == 2 and each.of.type.isForCases())) return throughPairs(w, each);

    const home = try homeOf(w, each);
    const gives_items = home != null and last_uses.givesItems(each) and w.kept.contains(each.locals[0]);
    if (gives_items) return throughOwn(w, each, home.?);

    try w.print("for (", .{});
    if (home) |number| try w.print("of_{d}", .{number}) else if (each.lent) try values.place(w, each.of) else try values.write(w, each.of);
    const ending = if (each.of.type.is == .list) ".items" else if (each.of.type.isForCases()) ".values[0..]" else if (each.lent) "[0..]" else "";
    try w.print("{s}) |{s}", .{ ending, if (each.lent) "*" else "" });

    const locals = each.locals;
    const number = w.helper();
    if (locals.len == 1) try w.name(locals[0].name, locals[0].id) else try w.print("item_{d}", .{number});
    try w.print("| {{\n", .{});
    if (locals.len > 1) for (locals, 0..) |local, i| {
        try w.print("const ", .{});
        try w.name(local.name, local.id);
        try w.print(" = {s}item_{d}[{d}];\n", .{ if (each.lent) "&" else "", number, i });
    };
    for (locals) |local| try use(w, local);
    try all(w, each.body.statements);
    try w.print("}}\n{s}", .{if (home != null) "}\n" else ""});
}

/// Nobody needs the list in this home for anything else, so each round has its item.
fn throughOwn(w: *Writer, each: Each, home: usize) Error!void {
    const local = each.locals[0];
    try w.print("for (of_{d}.items) |*item_{d}| {{\n", .{ home, home });
    if (w.kept.get(local).? == .surely) {
        try w.print("const shared_{d} = core.take(item_{d});\n", .{ local.id, home });
        try settle(w, local, .moved);
    } else {
        try w.print("const shared_{d} = of_{d}.give(item_{d});\n", .{ local.id, home, home });
        try settle(w, local, .given);
    }
    try all(w, each.body.statements);
    try w.print("}}\n}}\n", .{});
}

/// What a loop goes through stays as it was at the beginning. When that needs a variable, a block of Zig begins here.
fn homeOf(w: *Writer, each: Each) Error!?usize {
    if (each.lent) return null;
    const is_disturbed = each.locals[0].disturbed;
    const has_owner = borrowing.ownerOf(w, each.of) != .receiver;
    const gives_items = last_uses.givesItems(each) and w.kept.contains(each.locals[0]);
    const may_take = gives_items and values.mayTake(w, each.of);
    if (has_owner and !is_disturbed and !may_take) return null;

    const number = w.helper();
    const holds_memory = each.of.type.holdsMemory();
    const needs_all = gives_items and w.kept.get(each.locals[0]).? == .surely;
    const may_show_parts = !needs_all and (may_take or (!has_owner and !borrowing.isChangedIn(w, each.of, each.body)));
    try w.print("{{\n", .{});
    if (may_show_parts) try homes.nameBehind(w, each.of);
    try w.print("{s} of_{d} = ", .{ if (holds_memory) "var" else "const", number });
    if (may_show_parts) try values.held(w, each.of) else try values.kept(w, each.of);
    try w.print(";\n", .{});
    if (holds_memory) try w.print("defer core.drop(&of_{d});\n", .{number});
    return number;
}

/// A map, or `for side, count in counts`, which has a value for each case.
fn throughPairs(w: *Writer, each: Each) Error!void {
    const home = try homeOf(w, each);
    const number = w.helper();
    try w.print("{{\nconst pairs_{d} = ", .{number});
    if (home) |of| try w.print("of_{d}", .{of}) else try values.write(w, each.of);
    try w.print(";\nfor (pairs_{d}.keySlice(), pairs_{d}.valueSlice()) |", .{ number, number });
    for (each.locals, 0..) |local, i| {
        if (i > 0) try w.print(", ", .{});
        try w.name(local.name, local.id);
    }
    try w.print("| {{\n", .{});
    for (each.locals) |local| try use(w, local);
    try all(w, each.body.statements);
    try w.print("}}\n}}\n{s}", .{if (home != null) "}\n" else ""});
}

/// Places first, then the value, then the change. So nothing is worked out twice or too late.
fn changed(w: *Writer, to: []const code.Place, value: *const Expr) Error!void {
    if (value.addition()) |added| return grown(w, to[0].?, added);
    const number = w.helper();
    try w.print("{{\n", .{});
    for (to) |each| if (each) |place| try homes.nameWithin(w, place, value);

    const before = w.place.changed;
    w.place.changed = to[0];
    try w.print("const new_{d}: ", .{number});
    try types.write(w, value.type);
    try w.print(" = ", .{});
    try values.kept(w, value);
    try w.print(";\n", .{});
    w.place.changed = before;

    for (to, 0..) |place, i| {
        const ending = if (place) |known| try beginChange(w, known) else try dropped(w);
        try w.print("new_{d}", .{number});
        if (to.len > 1) try w.print("[{d}]", .{i});
        try w.print("{s};\n", .{ending});
    }
    try w.print("}}\n", .{});
}

/// What is there already stays where it is, as long as there is room behind it.
fn grown(w: *Writer, place: *const Expr, added: *const Expr) Error!void {
    const number = w.helper();
    try w.print("{{\n", .{});
    try homes.nameWithin(w, place, added);
    try w.print("const new_{d}: ", .{number});
    try types.write(w, added.type);
    try w.print(" = ", .{});
    try values.held(w, added);
    try w.print(";\ncore.grow(&", .{});
    try values.place(w, place);
    try w.print(", new_{d});\n}}\n", .{number});
}

/// Nobody needs it.
fn dropped(w: *Writer) Error![]const u8 {
    try w.print("core.discard(", .{});
    return ")";
}

/// Whatever was in the place is dropped. Gives what has to stand behind the new value.
fn beginChange(w: *Writer, place: *const Expr) Error![]const u8 {
    const is_whole_entry = place.is == .entry and place.is.entry.default == null;
    if (is_whole_entry) {
        try values.place(w, place.is.entry.of);
        try w.print(".set(", .{});
        try values.write(w, place.is.entry.key);
        try w.print(", ", .{});
        return ")";
    }
    if (!place.type.holdsMemory()) {
        try values.place(w, place);
        try w.print(" = ", .{});
        return "";
    }
    try w.print("core.put(&", .{});
    try values.place(w, place);
    try w.print(", ", .{});
    return ")";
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
                try values.kept(w, value);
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
