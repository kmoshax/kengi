//! `match` is a `switch` when it asks for the cases of an enum, and one `if` after another when it does not.
const std = @import("std");
const code = @import("../check/code.zig");
const statements = @import("statements.zig");
const values = @import("values.zig");
const Error = @import("writer.zig").Error;
const Expr = code.Expr;
const Local = @import("../check/program.zig").Local;
const Match = code.Match;
const Type = @import("../check/types.zig").Type;
const Writer = @import("writer.zig").Writer;

pub fn write(w: *Writer, match: Match, type_: *const Type) Error!void {
    if (match.of.type.is == .enumeration) return cases(w, match, type_);

    const number = w.helper();
    try w.print("(match_{d}: {{ var of_{d} = ", .{ number, number });
    try values.write(w, match.of);
    try w.print("; _ = &of_{d}; break :match_{d} ", .{ number, number });
    for (match.arms) |arm| {
        if (arm.patterns.len == 0) {
            try statements.valueOf(w, arm.body, type_);
            return w.print("; }})", .{});
        }
        try w.print("if (", .{});
        for (arm.patterns, 0..) |pattern, i| {
            if (i > 0) try w.print(" or ", .{});
            try test_(w, pattern, number);
        }
        try w.print(") ", .{});
        try statements.valueOf(w, arm.body, type_);
        try w.print(" else ", .{});
    }
    try w.print("unreachable; }})", .{});
}

fn test_(w: *Writer, pattern: Match.Pattern, number: usize) Error!void {
    switch (pattern) {
        .case => unreachable,
        .value => |value| {
            try w.print("core.equal(of_{d}, ", .{number});
            try values.write(w, value);
            try w.print(")", .{});
        },
        .range => |range| {
            try w.print("(of_{d} >= ", .{number});
            try values.write(w, range.from);
            try w.print(" and of_{d} {s} ", .{ number, if (range.reached) "<=" else "<" });
            try values.write(w, range.to);
            try w.print(")", .{});
        },
    }
}

fn cases(w: *Writer, match: Match, type_: *const Type) Error!void {
    const enumeration = match.of.type.is.enumeration;
    try w.print("(switch (", .{});
    try values.write(w, match.of);
    try w.print(") {{\n", .{});

    for (match.arms) |arm| {
        if (arm.patterns.len == 0) try w.print("else", .{});
        for (arm.patterns, 0..) |pattern, i| {
            try w.print("{s}.", .{if (i > 0) ", " else ""});
            try w.field(enumeration.cases[pattern.case.index].name);
        }
        try w.print(" => ", .{});
        try answer(w, match, arm, type_);
        try w.print(",\n", .{});
    }
    try w.print("}})", .{});
}

fn answer(w: *Writer, match: Match, arm: Match.Arm, type_: *const Type) Error!void {
    const carries = if (arm.patterns.len == 1) arm.patterns[0].case.carries else &.{};
    var used: std.ArrayList(*const Local) = .empty;
    for (carries) |local| if (local) |present| try used.append(w.arena, present);
    if (used.items.len == 0) return statements.valueOf(w, arm.body, type_);

    const number = w.helper();
    const fields = match.of.type.is.enumeration.cases[arm.patterns[0].case.index].carries;
    try w.print("|carried_{d}| ", .{number});
    const has_worth = arm.body.value != null and type_.is != .nothing and arm.body.value.?.type.is != .never;
    if (has_worth) try w.print("case_{d}: ", .{number});
    try w.print("{{\n", .{});
    for (carries, fields) |local, field| {
        const present = local orelse continue;
        try w.print("const ", .{});
        try statements.captured(w, present);
        try w.print(" = carried_{d}.", .{number});
        try w.field(field.name);
        try w.print(";\n", .{});
        if (present.disturbed) try statements.settle(w, present);
    }
    if (has_worth) try w.print("break :case_{d} ", .{number});
    try statements.withUsed(w, used.items, arm.body, type_);
    try w.print("{s}\n}}", .{if (has_worth) ";" else ""});
}

/// `match` without a value.
pub fn questions(w: *Writer, list: []const Expr.Question, type_: *const Type) Error!void {
    try w.print("(", .{});
    for (list) |question| {
        if (question.asked) |asked| {
            try w.print("if (", .{});
            try values.write(w, asked);
            try w.print(") ", .{});
        }
        try statements.valueOf(w, question.body, type_);
        if (question.asked != null) try w.print(" else ", .{});
    }
    try w.print(")", .{});
}
