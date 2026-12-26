//! Expressions in Zig. Each one is written so that it can stand anywhere.
const std = @import("std");
const borrowing = @import("borrowing.zig");
const calls = @import("calls.zig");
const code = @import("../check/code.zig");
const changes = @import("../check/changes.zig");
const homes = @import("homes.zig");
const interfaces = @import("interfaces.zig");
const last_uses = @import("last_uses.zig");
const lines = @import("lines.zig");
const matches = @import("matches.zig");
const statements = @import("statements.zig");
const things = @import("things.zig");
const types = @import("types.zig");
const Error = @import("writer.zig").Error;
const Expr = code.Expr;
const Field = @import("../check/program.zig").Field;
const Local = @import("../check/program.zig").Local;
const Type = @import("../check/types.zig").Type;
const Writer = @import("writer.zig").Writer;

/// What happens to a value once it is worked out.
pub const Want = enum {
    /// Somebody looks at it, and never drops it.
    seen,
    /// The same, but whoever looks at it drops it. It may show parts of what is still there then.
    held,
    /// It is stored, and shares nothing.
    kept,
};

pub fn kept(w: *Writer, value: *const Expr) Error!void {
    try wanted(w, value, .kept);
}

pub fn held(w: *Writer, value: *const Expr) Error!void {
    try wanted(w, value, .held);
}

/// It is only looked at, so it must belong to somebody already.
pub fn write(w: *Writer, value: *const Expr) Error!void {
    try wanted(w, value, .seen);
}

pub fn wanted(w: *Writer, value: *const Expr, want: Want) Error!void {
    if (w.named.get(value)) |known| {
        const owned = known.owned orelse return w.print("at_{d}", .{known.number});
        return if (want == .seen) w.print("at_{d}", .{known.number}) else taken(w, value, want, owned);
    }
    if (want == .seen) return expression(w, value, .seen);
    switch (borrowing.ownerOf(w, value)) {
        .nobody => try expression(w, value, .seen),
        .receiver => try expression(w, value, want),
        .other => {
            if (hasAnswers(value)) return expression(w, value, want);
            if (mayTake(w, value)) return taken(w, value, want, w.owned.get(changes.rootOf(value).?).?);
            try w.print("core.{s}(", .{if (want == .held) "lent" else "copy"});
            try expression(w, value, .seen);
            try w.print(")", .{});
        },
    }
}

/// Nobody needs it afterwards, and it belongs to nobody else.
pub fn mayTake(w: *const Writer, value: *const Expr) bool {
    if (!w.last_uses.contains(value)) return false;
    const owned = w.owned.get(changes.rootOf(value).?) orelse return false;
    return owned == .surely or !last_uses.isInList(value);
}

fn taken(w: *Writer, value: *const Expr, want: Want, owned: Writer.Owned) Error!void {
    if (value.isDeep()) return takenFromBelow(w, value, owned);

    const may_be_lent = want == .kept and owned == .maybe;
    if (may_be_lent) try w.print("core.owned(", .{});
    try w.print("core.take(&", .{});
    try place(w, value);
    try w.print("){s}", .{if (may_be_lent) ")" else ""});
}

fn takenFromBelow(w: *Writer, value: *const Expr, owned: Writer.Owned) Error!void {
    if (owned == .maybe) {
        try w.print("core.copy(", .{});
        try seen(w, value);
        return w.print(")", .{});
    }
    try place(w, value.is.field.of);
    try fieldOf(w, value.is.field);
    try w.print(".taken()", .{});
}

/// Each of its answers has an owner of its own.
pub fn hasAnswers(value: *const Expr) bool {
    return switch (value.is) {
        .choice, .missing, .there, .match, .questions => true,
        .convert => value.type.is == .maybe,
        else => false,
    };
}

fn expression(w: *Writer, value: *const Expr, want: Want) Error!void {
    try lines.comeTo(w, value);
    switch (value.is) {
        .whole => |whole| try typed(w, value.type, "{d}", .{whole}),
        .decimal => |decimal| try typed(w, value.type, "{e}", .{decimal}),
        .text => |text| try w.print("core.Text.fixed(\"{f}\")", .{std.zig.fmtString(text)}),
        .letter => |letter| try w.print("@as(u21, {d})", .{letter}),
        .boolean => |boolean| try w.print("{}", .{boolean}),
        .null => try typed(w, value.type, "null", .{}),
        .join => |parts| {
            const is_list = value.type.is == .list;
            const home = try homes.open(w, value, try operandsOf(w, parts, if (is_list) .held else .seen));
            try w.print("core.{s}(.{{", .{if (is_list) "joined" else "join"});
            if (is_list) try several(w, parts, held) else try several(w, parts, write);
            try w.print("}})", .{});
            try homes.close(w, home);
        },

        .local, .before, .held, .inside_state => try seen(w, value),
        .field, .item, .some, .entry, .as => try part(w, value, want),
        .constant => |constant| try w.name(constant.name, constant.id),
        .named => |function| try calls.asValue(w, function, value.type),
        .case_field => |field| {
            const home = try homes.open(w, value, &.{.{ .value = field.of }});
            try calls.caseFieldName(w, field.of.type.is.enumeration, field.index);
            try inBrackets(w, field.of);
            try homes.close(w, home);
        },

        .call => |call| try calls.write(w, call, value, want),
        .call_value => |call| {
            const home = try homes.open(w, value, try operandsBehind(w, .{ .value = call.of }, call.values, .held));
            try write(w, call.of);
            try w.print(".give(.{{", .{});
            try several(w, call.values, held);
            try w.print("}})", .{});
            try homes.close(w, home);
        },
        .ask => |ask| try interfaces.ask(w, ask, value),
        .crash => |why| {
            const home = try homes.open(w, value, &.{.{ .value = why }});
            try w.print("core.crash(", .{});
            try write(w, why);
            try w.print(".slice())", .{});
            try homes.close(w, home);
        },

        .make => |parts| {
            const home = try homes.open(w, value, try operandsOf(w, parts, .kept));
            try make(w, value.type, parts);
            try homes.close(w, home);
        },
        .case => |case| {
            const home = try homes.open(w, value, try operandsOf(w, case.carries, .kept));
            try makeCase(w, value.type, case.index, case.carries);
            try homes.close(w, home);
        },
        .list => |items| {
            const home = try homes.open(w, value, try operandsOf(w, items, .kept));
            try list(w, value.type, items);
            try homes.close(w, home);
        },
        .fill => |item| {
            if (borrowing.ownerOf(w, item) == .nobody) {
                const is_for_cases = value.type.isForCases();
                try start(w, value.type);
                try w.print("{s}@splat(", .{if (is_for_cases) ".{ .values = " else ""});
                try write(w, item);
                return w.print("){s})", .{if (is_for_cases) " }" else ""});
            }
            try w.print("core.{s}(", .{if (value.type.isForCases()) "forEachCase" else "everywhere"});
            try types.write(w, value.type);
            try w.print(", ", .{});
            try kept(w, item);
            try w.print(")", .{});
        },
        .repeated => |repeated| {
            const home = try homes.open(w, value, &.{ .{ .value = repeated.value, .how = .kept }, .{ .value = repeated.count } });
            try types.write(w, value.type);
            try w.print(".repeated(", .{});
            try kept(w, repeated.value);
            try w.print(", ", .{});
            try write(w, repeated.count);
            try w.print(")", .{});
            try homes.close(w, home);
        },
        .map => |pairs| {
            const home = try homes.open(w, value, try operandsOf(w, try flat(w, pairs), .kept));
            try types.write(w, value.type);
            try w.print(".of(&.{{", .{});
            for (pairs) |pair| {
                try w.print(".{{ ", .{});
                try several(w, &pair, kept);
                try w.print(" }}, ", .{});
            }
            try w.print("}})", .{});
            try homes.close(w, home);
        },
        .range => |range| {
            try start(w, value.type);
            try w.print(".{{ .from = ", .{});
            try write(w, range.from);
            try w.print(", .to = ", .{});
            try write(w, range.to);
            try w.print(", .reached = {} }})", .{range.reached});
        },
        .function => |function| try calls.inner(w, function, value.type),

        .two => try operation(w, value),
        .not => |inside| try prefixed(w, "!", inside),
        .minus => |inside| try prefixed(w, "-", inside),
        .flip => |inside| try prefixed(w, "~", inside),
        .lend => |inside| {
            try w.print("&", .{});
            try place(w, inside);
        },
        .round => |round| {
            try start(w, value.type);
            try w.print("@intFromFloat(@{t}(", .{round.how});
            try write(w, round.value);
            try w.print(")))", .{});
        },
        .sqrt => |of| try given(w, "@sqrt", of),
        .abs => |of| try given(w, "core.abs", of),
        .convert => |inside| try convert(w, value, inside, want),

        .in_state => |state| {
            try w.print("core.inState(", .{});
            try write(w, state.of);
            try w.print(", \"{f}\")", .{std.zig.fmtString(state.of.type.is.enumeration.cases[state.index].name)});
        },
        .is_case => |case| {
            const home = try homes.open(w, value, &.{.{ .value = case.of }});
            const may_be_missing = case.of.type.is == .maybe;
            try w.print("({s}", .{if (may_be_missing) "core.caseOf(" else ""});
            try write(w, case.of);
            try w.print("{s} == .", .{if (may_be_missing) ")" else ""});
            try w.field(case.of.type.present().is.enumeration.cases[case.index].name);
            try w.print(")", .{});
            try homes.close(w, home);
        },
        .everyone => try things.everyone(w, value.type.is.list),
        .remove => |thing| try things.remove(w, thing),
        .wait => |message| try things.reach(w, .wait, message),
        .together => |functions| try things.together(w, value, functions),

        .choice => |choice| {
            try w.print("(if (", .{});
            try write(w, choice.condition);
            try w.print(") ", .{});
            try wanted(w, choice.yes, want);
            try w.print(" else ", .{});
            try wanted(w, choice.no, want);
            try w.print(")", .{});
        },
        .missing => |missing| {
            try w.print("(", .{});
            try present(w, missing.of, want);
            try w.print(" orelse ", .{});
            try statements.valueOf(w, missing.then, value.type, want);
            try w.print(")", .{});
        },
        .there => |there| try ifThere(w, there, want),
        .failed => |failed| try caught(w, failed, value.type),
        .attempt => |inside| try attempt(w, inside),
        .match => |match| try matches.write(w, match, value.type, want),
        .questions => |questions| try matches.questions(w, questions, value.type, want),
        .leave => |leave| try statements.leave(w, leave),
    }
}

pub fn operandsOf(w: *Writer, list_: []const *const Expr, how: homes.Operand.How) Error![]const homes.Operand {
    const operands = try w.arena.alloc(homes.Operand, list_.len);
    for (list_, operands) |value, *operand| operand.* = .{ .value = value, .how = how };
    return operands;
}

pub fn operandsBehind(w: *Writer, first: homes.Operand, list_: []const *const Expr, how: homes.Operand.How) Error![]const homes.Operand {
    return std.mem.concat(w.arena, homes.Operand, &.{ &.{first}, try operandsOf(w, list_, how) });
}

fn flat(w: *Writer, pairs: []const [2]*const Expr) Error![]const *const Expr {
    var all: std.ArrayList(*const Expr) = .empty;
    for (pairs) |pair| try all.appendSlice(w.arena, &pair);
    return all.items;
}

/// What stands behind the dot or in brackets. When nobody owns the whole, only this part of it is kept.
fn part(w: *Writer, value: *const Expr, want: Want) Error!void {
    const home = try homes.open(w, value, switch (value.is) {
        .field => |field| &.{.{ .value = field.of }},
        .as => |of| &.{.{ .value = of }},
        .item => |item| &.{ .{ .value = item.of }, .{ .value = item.at } },
        .some => |some| &.{ .{ .value = some.of, .how = if (borrowing.isPlace(some.of)) .seen else .placed }, .{ .value = some.range.from }, .{ .value = some.range.to } },
        .entry => |entry| &.{ .{ .value = entry.of }, .{ .value = entry.key } },
        else => unreachable,
    });
    switch (value.is) {
        .entry => |entry| try lookedUp(w, entry, want),
        // The rest of it goes with its home.
        .field => |field| if (want == .seen) try seen(w, value) else try taken(w, value, want, w.named.get(field.of).?.owned.?),
        .item => |item| if (want == .seen) try seen(w, value) else try taken(w, value, want, w.named.get(item.of).?.owned.?),
        else => {
            if (want != .seen) try w.print("core.copy(", .{});
            if (value.is == .some) try some_(w, value.is.some) else try back(w, value);
            if (want != .seen) try w.print(")", .{});
        },
    }
    try homes.close(w, home);
}

/// `counts[word]`
fn lookedUp(w: *Writer, entry: @FieldType(Expr.Is, "entry"), want: Want) Error!void {
    if (entry.default != null) try w.print("(", .{});
    if (want != .seen) try w.print("core.copy(", .{});
    try seen(w, entry.of);
    try w.print(".get(", .{});
    try write(w, entry.key);
    try w.print(")", .{});
    if (want != .seen) try w.print(")", .{});
    const default = entry.default orelse return;
    try w.print(" orelse ", .{});
    try wanted(w, default, want);
    try w.print(")", .{});
}

fn back(w: *Writer, value: *const Expr) Error!void {
    const of = value.is.as;
    if (of.type.is == .kind) try things.back(w, of, value.type.is.maybe) else try interfaces.back(w, of, value.type.is.maybe);
}

/// `printer?.name`
fn ifThere(w: *Writer, there: @FieldType(Expr.Is, "there"), want: Want) Error!void {
    const is_own = borrowing.ownerOf(w, there.of) == .receiver;
    try w.print("(if (", .{});
    if (there.local.lent) {
        try placeThere(w, there.of);
    } else {
        try present(w, there.of, if (is_own) .kept else .seen);
        try w.print(") |", .{});
    }
    if (is_own or there.local.disturbed) {
        const number = w.helper();
        try w.print("shared_{d}| there_{d}: {{\n", .{ there.local.id, number });
        try statements.settle(w, there.local, if (is_own) .moved else .copied);
        try w.print("break :there_{d} ", .{number});
        try kept(w, there.then);
        return w.print(";\n}} else null)", .{});
    }
    try w.name(there.local.name, there.local.id);
    try w.print("| ", .{});
    try wanted(w, there.then, want);
    try w.print(" else null)", .{});
}

/// Zig gives a pointer to what is in this place, if there is something. Ends where the name for that follows.
pub fn placeThere(w: *Writer, value: *const Expr) Error!void {
    const is_whole_entry = value.is == .entry and value.is.entry.default == null;
    if (!is_whole_entry) {
        try place(w, value);
        return w.print(") |*", .{});
    }
    const entry = value.is.entry;
    const home = try homes.open(w, null, &.{ .{ .value = entry.of, .how = .lent }, .{ .value = entry.key } });
    try place(w, entry.of);
    try w.print(".known(", .{});
    try write(w, entry.key);
    try w.print(")", .{});
    try homes.close(w, home);
    try w.print(") |", .{});
}

/// It may be missing. A thing that is gone is missing too, wherever it was kept.
pub fn present(w: *Writer, value: *const Expr, want: Want) Error!void {
    const may_be_gone = value.type.is == .maybe and value.type.is.maybe.isThing();
    if (!may_be_gone) return wanted(w, value, want);
    try w.print("core.there(", .{});
    try write(w, value);
    try w.print(")", .{});
}

/// Zig is told the type of everything, because it would find others.
fn typed(w: *Writer, type_: *const Type, comptime text: []const u8, args: anytype) Error!void {
    try start(w, type_);
    try w.print(text ++ ")", args);
}

/// Has to be closed.
pub fn start(w: *Writer, type_: *const Type) Error!void {
    try w.print("@as(", .{});
    try types.write(w, type_);
    try w.print(", ", .{});
}

pub fn several(w: *Writer, list_: []const *const Expr, comptime one: fn (*Writer, *const Expr) Error!void) Error!void {
    for (list_, 0..) |value, i| {
        if (i > 0) try w.print(", ", .{});
        try one(w, value);
    }
}

fn inBrackets(w: *Writer, value: *const Expr) Error!void {
    try w.print("(", .{});
    try write(w, value);
    try w.print(")", .{});
}

fn given(w: *Writer, comptime function: []const u8, value: *const Expr) Error!void {
    try w.print(function, .{});
    try inBrackets(w, value);
}

fn prefixed(w: *Writer, comptime sign: []const u8, value: *const Expr) Error!void {
    try w.print("(" ++ sign, .{});
    try write(w, value);
    try w.print(")", .{});
}

/// Something that can also stand on the left of `=`.
pub fn place(w: *Writer, value: *const Expr) Error!void {
    try placeFor(w, value, .changing);
}

fn seen(w: *Writer, value: *const Expr) Error!void {
    try placeFor(w, value, .looking);
}

fn placeFor(w: *Writer, value: *const Expr, what: enum { looking, changing }) Error!void {
    if (w.named.contains(value)) return write(w, value);
    switch (value.is) {
        .local => |used| try local(w, used),
        .before => try placeFor(w, w.place.changed.?, what),
        .held => |thing| {
            try write(w, thing);
            try w.print(".held()", .{});
        },
        .inside_state => |state| {
            try placeFor(w, state.of, what);
            try w.print(".", .{});
            try w.field(state.of.type.is.enumeration.cases[state.index].name);
        },
        .field => |field| {
            try placeFor(w, field.of, what);
            try fieldOf(w, field);
            if (value.isDeep()) try w.print(".{s}().*", .{if (what == .looking) "seen" else "place"});
        },
        .item => |item| {
            try placeFor(w, item.of, what);
            if (item.of.type.isForCases()) {
                try w.print(".values[core.placeOf(", .{});
                try write(w, item.at);
                return w.print(")]", .{});
            }
            if (item.of.type.is == .list) try w.print(".items", .{});
            try lines.comeTo(w, value);
            try w.print("[core.place(", .{});
            try write(w, item.at);
            try w.print(")]", .{});
        },
        .entry => |entry| {
            const home = try homes.open(w, null, &.{ .{ .value = entry.of, .how = .lent }, .{ .value = entry.key }, .{ .value = entry.default.?, .how = .kept } });
            try place(w, entry.of);
            try w.print(".place(", .{});
            try write(w, entry.key);
            try w.print(", ", .{});
            try kept(w, entry.default.?);
            try w.print(")", .{});
            try homes.close(w, home);
            try w.print(".*", .{});
        },
        else => try write(w, value),
    }
}

/// `.name`, or `[1]` of a tuple.
fn fieldOf(w: *Writer, field: @FieldType(Expr.Is, "field")) Error!void {
    if (field.of.type.is != .structure) return w.print("[{d}]", .{field.index});
    try w.print(".", .{});
    try w.field(field.of.type.is.structure.fields[field.index].name);
}

fn local(w: *Writer, used: *const Local) Error!void {
    if (w.place.inner) |inner| {
        const is_from_outside = std.mem.indexOfScalar(*const Local, inner.uses, used) != null;
        if (is_from_outside) try w.print("uses_{d}.", .{inner.number});
        try w.name(used.name, used.id);
        const is_pointer = if (is_from_outside) inner.is_lent else isPointer(w, used);
        if (is_pointer) try w.print(".*", .{});
        return;
    }
    try w.name(used.name, used.id);
    if (isPointer(w, used)) try w.print(".*", .{});
}

/// What is changed for somebody else is received as a pointer.
pub fn isPointer(w: *const Writer, used: *const Local) bool {
    if (used.type.isThing()) return used.lent and !isSelf(w, used);
    if (isSelf(w, used)) return w.place.function.?.changes_self;
    return used.lent;
}

fn isSelf(w: *const Writer, used: *const Local) bool {
    return w.place.function != null and w.place.function.?.self == used;
}

fn some_(w: *Writer, some: @FieldType(Expr.Is, "some")) Error!void {
    const of = some.of;
    const is_list = of.type.is == .list;
    try w.print("core.List(", .{});
    try types.write(w, if (is_list) of.type.is.list else of.type.is.array.of);
    try w.print(").part({s}", .{if (is_list) "" else "(&"});
    try write(w, of);
    try w.print("{s}[core.place(", .{if (is_list) ".items" else ")"});
    try write(w, some.range.from);
    try w.print(")..core.{s}(", .{if (some.range.reached) "after" else "place"});
    try write(w, some.range.to);
    try w.print(")])", .{});
}

fn make(w: *Writer, type_: *const Type, parts: []const *const Expr) Error!void {
    if (type_.is == .tuple or type_.is == .number) {
        try start(w, type_);
        try w.print(".{{ ", .{});
        try several(w, parts, kept);
        return w.print(" }})", .{});
    }
    if (type_.is == .thing) {
        try types.write(w, type_);
        try w.print(".make(", .{});
        try fieldsOf(w, type_.is.thing.fields.fields, parts);
        return w.print(")", .{});
    }
    try start(w, type_);
    try fieldsOf(w, type_.is.structure.fields, parts);
    try w.print(")", .{});
}

fn fieldsOf(w: *Writer, fields: []const Field, parts: []const *const Expr) Error!void {
    try w.print(".{{ ", .{});
    for (fields, parts) |field, value| {
        try w.print(".", .{});
        try w.field(field.name);
        try w.print(" = {s}", .{if (field.deep) ".of(" else ""});
        try kept(w, value);
        try w.print("{s}, ", .{if (field.deep) ")" else ""});
    }
    try w.print("}}", .{});
}

fn makeCase(w: *Writer, type_: *const Type, index: usize, carries: []const *const Expr) Error!void {
    const case = type_.is.enumeration.cases[index];
    try start(w, type_);
    const is_only_name = carries.len == 0 and case.inside == null;
    if (is_only_name) {
        try w.print(".", .{});
        try w.field(case.name);
        return w.print(")", .{});
    }
    try w.print(".{{ .", .{});
    try w.field(case.name);
    try w.print(" = ", .{});
    try fieldsOf(w, case.carries, carries);
    try w.print(" }})", .{});
}

fn list(w: *Writer, type_: *const Type, items: []const *const Expr) Error!void {
    if (type_.is == .array) {
        const is_for_cases = type_.isForCases();
        try start(w, type_);
        try w.print("{s}.{{ ", .{if (is_for_cases) ".{ .values = " else ""});
        try several(w, items, kept);
        return w.print(" }}{s})", .{if (is_for_cases) " }" else ""});
    }
    if (items.len == 0) return typed(w, type_, ".{{}}", .{});
    try types.write(w, type_);
    try w.print(".of(&.{{ ", .{});
    try several(w, items, kept);
    try w.print(" }})", .{});
}

fn operation(w: *Writer, value: *const Expr) Error!void {
    const left = value.is.two.left;
    const right = value.is.two.right;
    const is_whole = left.type.is == .number and left.type.is.number.whole;
    const is_counted = isOneNumber(left.type) or left.type.is == .letter;
    const is_simple = is_counted or left.type.is == .boolean;
    const home = if (is_simple) null else try homes.open(w, value, &.{ .{ .value = left }, .{ .value = right } });
    switch (value.is.two.operator) {
        .@"&&" => try between(w, left, "and", right),
        .@"||" => try between(w, left, "or", right),
        .@"==" => if (is_simple) try between(w, left, "==", right) else try called(w, "core.equal", left, right),
        .@"!=" => if (is_simple) try between(w, left, "!=", right) else {
            try w.print("!", .{});
            try called(w, "core.equal", left, right);
        },
        .@"/" => if (is_whole) try called(w, "@divFloor", left, right) else try between(w, left, "/", right),
        .@"%" => try called(w, "@mod", left, right),
        .@"<<" => try called(w, "core.shiftLeft", left, right),
        .@">>" => try called(w, "core.shiftRight", left, right),
        .@"<" => if (is_counted) try between(w, left, "<", right) else try called(w, "core.before", left, right),
        .@">" => if (is_counted) try between(w, left, ">", right) else try called(w, "core.before", right, left),
        .@"<=" => if (is_counted) try between(w, left, "<=", right) else {
            try w.print("!", .{});
            try called(w, "core.before", right, left);
        },
        .@">=" => if (is_counted) try between(w, left, ">=", right) else {
            try w.print("!", .{});
            try called(w, "core.before", left, right);
        },
        inline .@"+", .@"-", .@"*", .@"+%", .@"-%", .@"*%", .@"&", .@"|", .@"^" => |same| try between(w, left, @tagName(same), right),
        .@"..<", .@"..=" => unreachable,
    }
    try homes.close(w, home);
}

fn isOneNumber(type_: *const Type) bool {
    return type_.is == .number and type_.is.number.wide == 1;
}

fn between(w: *Writer, left: *const Expr, comptime sign: []const u8, right: *const Expr) Error!void {
    try w.print("(", .{});
    try write(w, left);
    try w.print(" " ++ sign ++ " ", .{});
    try write(w, right);
    try w.print(")", .{});
}

fn called(w: *Writer, comptime function: []const u8, left: *const Expr, right: *const Expr) Error!void {
    try w.print(function ++ "(", .{});
    try write(w, left);
    try w.print(", ", .{});
    try write(w, right);
    try w.print(")", .{});
}

/// Whether what already has a name in Zig, which nobody has to drop here, is equal to this.
pub fn isSame(w: *Writer, comptime other: []const u8, args: anytype, value: *const Expr) Error!void {
    const home = try homes.open(w, value, &.{.{ .value = value }});
    try w.print("core.equal(" ++ other ++ ", ", args);
    try write(w, value);
    try w.print(")", .{});
    try homes.close(w, home);
}

fn convert(w: *Writer, whole: *const Expr, value: *const Expr, want: Want) Error!void {
    const to = whole.type;
    switch (to.is) {
        .maybe => {
            try start(w, to);
            try wanted(w, value, want);
            try w.print(")", .{});
        },
        .interface => |interface| try interfaces.into(w, interface, value),
        .kind => try things.into(w, value),
        .text => {
            const home = try homes.open(w, whole, &.{.{ .value = value }});
            try w.print("core.written(", .{});
            try write(w, value);
            try w.print(")", .{});
            try homes.close(w, home);
        },
        .letter, .number => {
            if (value.type.is == .tuple) return vector(w, value, to);
            if (to.is == .number and to.is.number.wide > 1 and isOneNumber(value.type)) return everywhere(w, value, to);
            const from_whole = value.type.is == .letter or value.type.is.number.whole;
            const to_whole = to.is == .letter or to.is.number.whole;
            const how = if (from_whole and to_whole) "@intCast(" else if (from_whole) "@floatFromInt(" else "@floatCast(";
            try start(w, to);
            try w.print("{s}", .{how});
            try write(w, value);
            try w.print("))", .{});
        },
        else => unreachable,
    }
}

/// A tuple of numbers, side by side.
fn vector(w: *Writer, value: *const Expr, to: *const Type) Error!void {
    try w.print("core.vector(", .{});
    try types.write(w, to);
    try w.print(", ", .{});
    try write(w, value);
    try w.print(")", .{});
}

/// One number in every part.
fn everywhere(w: *Writer, value: *const Expr, to: *const Type) Error!void {
    try start(w, to);
    try w.print("@splat(core.number(", .{});
    try types.number(w, to.is.number.part());
    try w.print(", ", .{});
    try write(w, value);
    try w.print(")))", .{});
}

fn attempt(w: *Writer, inside: *const Expr) Error!void {
    const number = w.helper();
    const allowed = w.place.gives.?.is.fails.mistake;
    const found = inside.type.is.fails.mistake;

    try w.print("(switch (", .{});
    try kept(w, inside);
    try w.print(") {{ .good => |good_{d}| good_{d}, .bad => |bad_{d}| return .{{ .bad = ", .{ number, number, number });
    const becomes_any = allowed == null and found != null;
    if (becomes_any) {
        try interfaces.beginInto(w, types.anyMistake(w).is.interface, found.?);
        try w.print("bad_{d}", .{number});
        try interfaces.endInto(w, types.anyMistake(w).is.interface, found.?);
    } else try w.print("bad_{d}", .{number});
    try w.print(" }} }})", .{});
}

/// Whoever handles a mistake owns it, also without giving it a name.
fn caught(w: *Writer, failed: @FieldType(Expr.Is, "failed"), type_: *const Type) Error!void {
    const number = w.helper();
    const is_dropped = type_.is == .nothing and failed.of.type.is.fails.value.is != .nothing;
    try w.print("(switch (", .{});
    try kept(w, failed.of);
    try w.print(") {{ .good => |good_{d}| {s}(good_{d}), .bad => |", .{ number, if (is_dropped) "core.discard" else "", number });
    if (failed.mistake) |mistake| {
        try w.print("shared_{d}| ", .{mistake.id});
        try statements.withOwn(w, mistake, failed.then, type_);
    } else {
        try w.print("bad_{d}| ", .{number});
        try statements.withoutMistake(w, number, failed.then, type_);
    }
    try w.print(" }})", .{});
}
