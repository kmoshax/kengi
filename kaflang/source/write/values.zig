//! Expressions in Zig. Each one is written so that it can stand anywhere.
const std = @import("std");
const borrowing = @import("borrowing.zig");
const calls = @import("calls.zig");
const code = @import("../check/code.zig");
const interfaces = @import("interfaces.zig");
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

/// The value is stored somewhere, so it shares nothing.
pub fn kept(w: *Writer, value: *const Expr) Error!void {
    try copiedIf(w, value, borrowing.needsCopy(value));
}

pub fn copiedIf(w: *Writer, value: *const Expr, needs_copy: bool) Error!void {
    if (!needs_copy) return write(w, value);
    try w.print("core.copy(", .{});
    try write(w, value);
    try w.print(")", .{});
}

pub fn write(w: *Writer, value: *const Expr) Error!void {
    if (w.named.get(value)) |number| return w.print("at_{d}", .{number});
    try lines.comeTo(w, value);
    switch (value.is) {
        .whole => |whole| try typed(w, value.type, "{d}", .{whole}),
        .decimal => |decimal| try typed(w, value.type, "{e}", .{decimal}),
        .text => |text| try w.print("@as([]const u8, \"{f}\")", .{std.zig.fmtString(text)}),
        .letter => |letter| try w.print("@as(u21, {d})", .{letter}),
        .boolean => |boolean| try w.print("{}", .{boolean}),
        .null => try typed(w, value.type, "null", .{}),
        .join => |parts| {
            try w.print("core.join(.{{", .{});
            try severalSeen(w, parts);
            try w.print("}})", .{});
        },

        .local, .before, .field, .item, .held, .inside_state => try place(w, value),
        .constant => |constant| try w.name(constant.name, constant.id),
        .named => |function| try calls.asValue(w, function, value.type),
        .case_field => |field| {
            try calls.caseFieldName(w, field.of.type.is.enumeration, field.index);
            try inBrackets(w, field.of);
        },
        .some => |some| try part(w, some.of, some.range),
        .entry => |entry| {
            if (entry.default != null) try w.print("(", .{});
            try seen(w, entry.of, &.{entry.key});
            try w.print(".get(", .{});
            try write(w, entry.key);
            try w.print(")", .{});
            const default = entry.default orelse return;
            try w.print(" orelse ", .{});
            try write(w, default);
            try w.print(")", .{});
        },

        .call => |call| try calls.write(w, call, value.type),
        .call_value => |call| {
            try write(w, call.of);
            try w.print(".run(.{{", .{});
            try severalSeen(w, call.values);
            try w.print("}})", .{});
        },
        .ask => |ask| try interfaces.ask(w, ask),
        .crash => |why| {
            try w.print("core.crash(", .{});
            try write(w, why);
            try w.print(")", .{});
        },

        .make => |parts| try make(w, value.type, parts),
        .case => |case| try makeCase(w, value.type, case.index, case.carries),
        .list => |items| try list(w, value.type, items),
        .fill => |item| {
            try start(w, value.type);
            try w.print("@splat(", .{});
            try kept(w, item);
            try w.print("))", .{});
        },
        .map => |pairs| {
            try types.write(w, value.type);
            try w.print(".of(&.{{", .{});
            for (pairs) |pair| {
                try w.print(".{{ ", .{});
                try kept(w, pair[0]);
                try w.print(", ", .{});
                try kept(w, pair[1]);
                try w.print(" }}, ", .{});
            }
            try w.print("}})", .{});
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
        .convert => |inside| try convert(w, inside, value.type),
        .as => |inside| if (inside.type.is == .kind)
            try things.back(w, inside, value.type.is.maybe)
        else
            try interfaces.back(w, inside, value.type.is.maybe),

        .in_state => |state| {
            try w.print("core.inState(", .{});
            try write(w, state.of);
            try w.print(", \"{f}\")", .{std.zig.fmtString(state.of.type.is.enumeration.cases[state.index].name)});
        },
        .is_case => |case| {
            try w.print("(", .{});
            try write(w, case.of);
            try w.print(" == .", .{});
            try w.field(case.of.type.is.enumeration.cases[case.index].name);
            try w.print(")", .{});
        },
        .everyone => try things.everyone(w, value.type.is.list),
        .remove => |thing| try things.remove(w, thing),
        .wait => |message| try things.reach(w, .wait, message),

        .choice => |choice| {
            try w.print("(if (", .{});
            try write(w, choice.condition);
            try w.print(") ", .{});
            try write(w, choice.yes);
            try w.print(" else ", .{});
            try write(w, choice.no);
            try w.print(")", .{});
        },
        .missing => |missing| {
            try w.print("(", .{});
            try present(w, missing.of);
            try w.print(" orelse ", .{});
            try statements.valueOf(w, missing.then, value.type);
            try w.print(")", .{});
        },
        .there => |there| {
            try w.print("(if (", .{});
            try present(w, there.of);
            try w.print(") |", .{});
            try w.name(there.local.name, there.local.id);
            try w.print("| ", .{});
            try write(w, there.then);
            try w.print(" else null)", .{});
        },
        .failed => |failed| try caught(w, failed, value.type),
        .attempt => |inside| try attempt(w, inside),
        .match => |match| try matches.write(w, match, value.type),
        .questions => |questions| try matches.questions(w, questions, value.type),
        .leave => |leave| try statements.leave(w, leave),
    }
}

/// It may be missing. A thing that is gone is missing too, wherever it was kept.
pub fn present(w: *Writer, value: *const Expr) Error!void {
    const may_be_gone = value.type.is == .maybe and value.type.is.maybe.isThing();
    if (!may_be_gone) return write(w, value);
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

/// It is only looked at, together with what stands beside it.
pub fn seen(w: *Writer, value: *const Expr, beside: []const *const Expr) Error!void {
    try copiedIf(w, value, borrowing.isDisturbedBy(value, beside));
}

fn severalSeen(w: *Writer, list_: []const *const Expr) Error!void {
    for (list_, 0..) |value, i| {
        if (i > 0) try w.print(", ", .{});
        try seen(w, value, list_);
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
    switch (value.is) {
        .local => |used| try local(w, used),
        .before => try place(w, w.place.changed.?),
        .held => |thing| {
            try write(w, thing);
            try w.print(".held()", .{});
        },
        .inside_state => |state| {
            try place(w, state.of);
            try w.print(".", .{});
            try w.field(state.of.type.is.enumeration.cases[state.index].name);
        },
        .field => |field| {
            try place(w, field.of);
            switch (field.of.type.is) {
                .tuple, .number => try w.print("[{d}]", .{field.index}),
                .structure => |structure| {
                    try w.print(".", .{});
                    try w.field(structure.fields[field.index].name);
                },
                else => unreachable,
            }
        },
        .item => |item| {
            if (borrowing.isDisturbedBy(item.of, &.{item.at})) try copiedIf(w, item.of, true) else try place(w, item.of);
            if (item.of.type.is == .list) try w.print(".items", .{});
            try lines.comeTo(w, value);
            try w.print("[core.place(", .{});
            try write(w, item.at);
            try w.print(")]", .{});
        },
        .entry => |entry| {
            try place(w, entry.of);
            try w.print(".place(", .{});
            try write(w, entry.key);
            try w.print(", ", .{});
            try kept(w, entry.default.?);
            try w.print(").*", .{});
        },
        else => try write(w, value),
    }
}

fn local(w: *Writer, used: *const Local) Error!void {
    if (w.place.inner) |inner| {
        const is_from_outside = std.mem.indexOfScalar(*const Local, inner.uses, used) != null;
        if (is_from_outside) try w.print("uses_{d}.", .{inner.number});
        try w.name(used.name, used.id);
        if (!is_from_outside and isPointer(w, used)) try w.print(".*", .{});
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

fn part(w: *Writer, of: *const Expr, range: code.Range) Error!void {
    const is_list = of.type.is == .list;
    try w.print("core.List(", .{});
    try types.write(w, if (is_list) of.type.is.list else of.type.is.array.of);
    try w.print(").view({s}", .{if (is_list) "" else "(&"});
    try seen(w, of, &.{ range.from, range.to });
    try w.print("{s}[core.place(", .{if (is_list) ".items" else ")"});
    try write(w, range.from);
    try w.print(")..core.{s}(", .{if (range.reached) "after" else "place"});
    try write(w, range.to);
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
        try w.print(" = ", .{});
        try kept(w, value);
        try w.print(", ", .{});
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
        try start(w, type_);
        try w.print(".{{ ", .{});
        try several(w, items, kept);
        return w.print(" }})", .{});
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
    const is_simple = isOneNumber(left.type) or left.type.is == .letter or left.type.is == .boolean;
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
        .@"<" => if (is_simple) try between(w, left, "<", right) else try called(w, "core.before", left, right),
        .@">" => if (is_simple) try between(w, left, ">", right) else try called(w, "core.before", right, left),
        .@"<=" => if (is_simple) try between(w, left, "<=", right) else {
            try w.print("!", .{});
            try called(w, "core.before", right, left);
        },
        .@">=" => if (is_simple) try between(w, left, ">=", right) else {
            try w.print("!", .{});
            try called(w, "core.before", left, right);
        },
        inline .@"+", .@"-", .@"*", .@"+%", .@"-%", .@"*%", .@"&", .@"|", .@"^" => |same| try between(w, left, @tagName(same), right),
        .@"..<", .@"..=" => unreachable,
    }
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
    try seen(w, left, &.{right});
    try w.print(", ", .{});
    try seen(w, right, &.{left});
    try w.print(")", .{});
}

fn convert(w: *Writer, value: *const Expr, to: *const Type) Error!void {
    switch (to.is) {
        .maybe => {
            try start(w, to);
            try write(w, value);
            try w.print(")", .{});
        },
        .interface => |interface| try interfaces.into(w, interface, value),
        .kind => |kind| try things.into(w, kind, value),
        .text => {
            try w.print("core.written(", .{});
            try write(w, value);
            try w.print(")", .{});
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
    try write(w, inside);
    try w.print(") {{ .good => |good_{d}| good_{d}, .bad => |bad_{d}| return .{{ .bad = ", .{ number, number, number });
    const becomes_any = allowed == null and found != null;
    if (becomes_any) {
        try interfaces.beginInto(w, types.anyMistake(w).is.interface, found.?);
        try w.print("bad_{d}", .{number});
        try interfaces.endInto(w, types.anyMistake(w).is.interface, found.?);
    } else try w.print("bad_{d}", .{number});
    try w.print(" }} }})", .{});
}

fn caught(w: *Writer, failed: @FieldType(Expr.Is, "failed"), type_: *const Type) Error!void {
    const number = w.helper();
    try w.print("(switch (", .{});
    try write(w, failed.of);
    try w.print(") {{ .good => |good_{d}| good_{d}, .bad => ", .{ number, number });
    const mistake = failed.mistake orelse {
        try statements.valueOf(w, failed.then, type_);
        return w.print(" }})", .{});
    };
    try w.print("|", .{});
    try w.name(mistake.name, mistake.id);
    try w.print("| ", .{});
    try statements.withUsed(w, &.{mistake}, failed.then, type_);
    try w.print(" }})", .{});
}
