//! `match` is a `switch` when it asks for the cases of an enum, and one `if` after another when it does not.
const std = @import("std");
const borrowing = @import("borrowing.zig");
const code = @import("../check/code.zig");
const statements = @import("statements.zig");
const values = @import("values.zig");
const Error = @import("writer.zig").Error;
const Expr = code.Expr;
const Local = @import("../check/program.zig").Local;
const Match = code.Match;
const Type = @import("../check/types.zig").Type;
const Writer = @import("writer.zig").Writer;

pub fn write(w: *Writer, match: Match, type_: *const Type, want: values.Want) Error!void {
    const has_owner = borrowing.ownerOf(w, match.of) != .receiver;
    const is_about_cases = match.enumeration() != null;
    if (has_owner and match.of.type.is == .enumeration) return cases(w, match, null, type_, want);

    const number = w.helper();
    try w.print("(match_{d}: {{ var of_{d} = ", .{ number, number });
    if (has_owner) {
        try values.write(w, match.of);
        try w.print("; _ = &of_{d}; ", .{number});
    } else {
        try values.kept(w, match.of);
        try w.print("; defer core.drop(&of_{d}); ", .{number});
    }
    try w.print("break :match_{d} ", .{number});
    // What was made for this is gone afterwards, so nothing that comes out may be a part of it.
    const inner: values.Want = if (has_owner) want else .kept;
    if (is_about_cases) try cases(w, match, number, type_, inner) else try questionsAbout(w, match, number, type_, inner);
    try w.print("; }})", .{});
}

fn questionsAbout(w: *Writer, match: Match, number: usize, type_: *const Type, want: values.Want) Error!void {
    for (match.arms) |arm| {
        if (arm.patterns.len == 0) return statements.valueOf(w, arm.body, type_, want);
        try w.print("if (", .{});
        for (arm.patterns, 0..) |pattern, i| {
            if (i > 0) try w.print(" or ", .{});
            try test_(w, pattern, number);
        }
        try w.print(") ", .{});
        try statements.valueOf(w, arm.body, type_, want);
        try w.print(" else ", .{});
    }
    try w.print("unreachable", .{});
}

fn test_(w: *Writer, pattern: Match.Pattern, number: usize) Error!void {
    switch (pattern) {
        .case => unreachable,
        .missing => try w.print("core.there(of_{d}) == null", .{number}),
        .value => |value| try values.isSame(w, "of_{d}", .{number}, value),
        .range => |range| {
            try w.print("(of_{d} >= ", .{number});
            try values.write(w, range.from);
            try w.print(" and of_{d} {s} ", .{ number, if (range.reached) "<=" else "<" });
            try values.write(w, range.to);
            try w.print(")", .{});
        },
    }
}

/// `home` is the number of the variable that `match.of` is in, if it needs one. What may be missing always does.
fn cases(w: *Writer, match: Match, home: ?usize, type_: *const Type, want: values.Want) Error!void {
    const may_be_missing = match.of.type.is == .maybe;
    try w.print("(switch (", .{});
    if (may_be_missing) try w.print("core.caseOf(", .{});
    if (home) |number| try w.print("of_{d}", .{number}) else try values.write(w, match.of);
    if (may_be_missing) try w.print(")", .{});
    try w.print(") {{\n", .{});

    for (match.arms) |arm| {
        if (arm.patterns.len == 0) try w.print("else", .{});
        for (arm.patterns, 0..) |pattern, i| {
            try w.print("{s}.", .{if (i > 0) ", " else ""});
            try w.field(if (pattern == .case) match.enumeration().?.cases[pattern.case.index].name else "null");
        }
        try w.print(" => ", .{});
        try answer(w, match, arm, if (may_be_missing) home else null, type_, want);
        try w.print(",\n", .{});
    }
    try w.print("}})", .{});
}

/// Zig shows what a case carries, unless it was asked for something that may be missing. Then it is in the variable with the number `home`.
fn answer(w: *Writer, match: Match, arm: Match.Arm, home: ?usize, type_: *const Type, want: values.Want) Error!void {
    const carries = if (arm.patterns.len == 1 and arm.patterns[0] == .case) arm.patterns[0].case.carries else &.{};
    var used: std.ArrayList(*const Local) = .empty;
    for (carries) |local| if (local) |present| try used.append(w.arena, present);
    if (used.items.len == 0) return statements.valueOf(w, arm.body, type_, want);

    const number = w.helper();
    const case = match.enumeration().?.cases[arm.patterns[0].case.index];
    if (home == null) try w.print("|carried_{d}| ", .{number});
    const has_worth = arm.body.value != null and type_.is != .nothing and arm.body.value.?.type.is != .never;
    if (has_worth) try w.print("case_{d}: ", .{number});
    try w.print("{{\n", .{});
    if (home) |of| {
        try w.print("const carried_{d} = of_{d}.?.", .{ number, of });
        try w.field(case.name);
        try w.print(";\n", .{});
    }
    var is_own_copy = false;
    for (carries, case.carries) |local, field| {
        const present = local orelse continue;
        const how = statements.howToShow(present);
        try w.print("const ", .{});
        try statements.captured(w, present, how);
        try w.print(" = carried_{d}.", .{number});
        try w.field(field.name);
        if (field.deep) try w.print(".seen().*", .{});
        try w.print(";\n", .{});
        if (how != .shown) is_own_copy = true;
        if (how != .shown) try statements.settle(w, present, how);
    }
    if (has_worth) try w.print("break :case_{d} ", .{number});
    try statements.withUsed(w, used.items, arm.body, type_, if (is_own_copy) .kept else want);
    try w.print("{s}\n}}", .{if (has_worth) ";" else ""});
}

/// `match` without a value.
pub fn questions(w: *Writer, list: []const Expr.Question, type_: *const Type, want: values.Want) Error!void {
    try w.print("(", .{});
    for (list) |question| {
        if (question.asked) |asked| {
            try w.print("if (", .{});
            try values.write(w, asked);
            try w.print(") ", .{});
        }
        try statements.valueOf(w, question.body, type_, want);
        if (question.asked != null) try w.print(" else ", .{});
    }
    try w.print(")", .{});
}
