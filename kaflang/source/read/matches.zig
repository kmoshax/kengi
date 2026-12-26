//! Reads `match` and its arms.
const std = @import("std");
const tree = @import("../tree.zig");
const code = @import("code.zig");
const expressions = @import("expressions.zig");
const Reader = @import("reader.zig").Reader;
const Error = @import("reader.zig").Error;
const Arm = tree.Match.Arm;
const Pattern = tree.Match.Pattern;

/// `match` is a word only where something to match follows it.
pub fn atMatch(reader: *const Reader) bool {
    if (atQuestions(reader) or atBrackets(reader)) return true;
    return reader.atWord("match", &.{ .name, .number, .text, .letter, .self, .@"try", .wait });
}

/// `match (a + b) { ... }`, and not `match(a, b)`, which calls something of that name.
fn atBrackets(reader: *const Reader) bool {
    const stands_apart = reader.next().span.from > reader.now().span.to;
    return stands_apart and reader.atWord("match", &.{.@"("});
}

/// `match { a > b => ... }` has nothing to match, and asks one arm after another.
fn atQuestions(reader: *const Reader) bool {
    return !reader.in_head and reader.atWord("match", &.{.@"{"});
}

pub fn match(reader: *Reader) Error!*const tree.Expr {
    const from = reader.now().span.from;
    const has_questions = atQuestions(reader);
    _ = reader.takeAs(.word);
    const of = if (has_questions) null else try expressions.head(reader);
    const arms = try reader.block(Arm, if (has_questions) questionArm else casesArm);
    if (arms.len == 0) return reader.refuse(from, "this match has no answers");
    return expressions.node(reader, from, .{ .match = .{ .of = of, .arms = arms } });
}

fn questionArm(reader: *Reader) Error!Arm {
    if (reader.at(.@"else")) return elseArm(reader);
    const from = reader.now().span.from;
    const question = try expressions.restBefore(reader, try expressions.operation(reader), .arrow);
    const body = try answer(reader);
    return .{ .span = reader.since(from), .is = .{ .question = question }, .body = body };
}

fn casesArm(reader: *Reader) Error!Arm {
    if (reader.at(.@"else")) return elseArm(reader);
    const from = reader.now().span.from;
    var cases: std.ArrayList(Pattern) = .empty;
    while (true) {
        try cases.append(reader.arena, try pattern(reader));
        if (!reader.eat(.@",")) break;
    }
    const body = try answer(reader);
    return .{ .span = reader.since(from), .is = .{ .cases = cases.items }, .body = body };
}

fn elseArm(reader: *Reader) Error!Arm {
    const from = reader.take().span.from;
    const body = try answer(reader);
    return .{ .span = reader.since(from), .is = .otherwise, .body = body };
}

fn pattern(reader: *Reader) Error!Pattern {
    if (reader.at(.@".")) return reader.fail("a case is written without a dot here");
    if (reader.at(.name)) {
        const name = try reader.name();
        if (std.mem.eql(u8, name.text, "_")) return reader.refuse(name.span.from, "else answers whatever is left");
        const carries = if (reader.eat(.@"(")) try reader.list(tree.Name, .@")", Reader.name) else &.{};
        return .{ .case = .{ .name = name, .carries = carries } };
    }

    if (reader.at(.@"(")) return reader.refuse(reader.now().span.from, "one value is matched at a time, and the next one behind => with a match of its own");

    const at_value = reader.atAny(&.{ .number, .text, .letter, .@"-", .true, .false, .null });
    if (!at_value) return reader.fail("wanted a case or a value");
    const first = try expressions.single(reader);
    const operator = expressions.atOperator(reader) orelse return .{ .value = first };
    const is_range = operator == .@"..<" or operator == .@"..=";
    if (!is_range) return .{ .value = first };

    _ = reader.take();
    return .{ .range = .{ .from = first, .operator = operator, .to = try expressions.single(reader) } };
}

fn answer(reader: *Reader) Error!tree.Body {
    try reader.need(.@"=>");
    return if (code.atLeave(reader)) .{ .value = try expressions.leaving(reader) } else code.shortBody(reader);
}
