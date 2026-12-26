//! `match` answers every case.
const std = @import("std");
const tree = @import("../tree.zig");
const changes = @import("changes.zig");
const close = @import("close.zig");
const code = @import("code.zig");
const declarations = @import("declarations.zig");
const values = @import("values.zig");
const Block = code.Block;
const Body = @import("body.zig").Body;
const Error = @import("checker.zig").Error;
const Expr = code.Expr;
const Local = @import("program.zig").Local;
const Match = code.Match;
const Span = @import("../source.zig").Span;
const Type = @import("types.zig").Type;

pub fn match(body: *Body, written: tree.Match, wanted: ?*const Type, span: Span) Error!*const Expr {
    const of = written.of orelse return questions(body, written.arms, wanted, span);
    const value = try values.settled(body, of, null);
    const shown = value.type.present();
    if (shown.is == .enumeration) try declarations.readyEnum(body.checker, shown.is.enumeration);

    const needed = needs(body, wanted);
    const arms = try body.checker.arena.alloc(Match.Arm, written.arms.len);
    const blocks = try body.checker.arena.alloc(Block, written.arms.len);
    for (written.arms, arms, blocks, 0..) |arm, *to, *block, i| {
        const start = body.mark();
        defer body.leave(start);
        to.patterns = try patterns(body, arm, value.type);
        try needNewCases(body, arms[0..i], to.patterns, value.type, arm.span);

        const watch = changes.watch(body);
        block.* = try values.alternative(body, arm.body, needed, wanted, arm.span);
        try watch.end(body, value, body.locals.items[start..]);
    }
    try needEveryCase(body, value.type, arms, span);

    const type_ = try meet(body, written.arms, blocks, needed);
    for (arms, blocks) |*arm, block| arm.body = block;
    return body.expr(type_, .{ .match = .{ .of = value, .arms = arms } });
}

fn questions(body: *Body, written: []const tree.Match.Arm, wanted: ?*const Type, span: Span) Error!*const Expr {
    const boolean = try body.plain(.boolean);
    const needed = needs(body, wanted);
    const asked = try body.checker.arena.alloc(?*const Expr, written.len);
    const blocks = try body.checker.arena.alloc(Block, written.len);
    for (written, asked, blocks) |arm, *question, *block| {
        question.* = if (arm.is == .question) try values.settled(body, arm.is.question, boolean) else null;
        block.* = try values.alternative(body, arm.body, needed, wanted, arm.span);
    }
    if (written[written.len - 1].is != .otherwise) return body.fail(span, "the last answer is else, for when nothing else is true", .{});

    const type_ = try meet(body, written, blocks, needed);
    const list = try body.checker.arena.alloc(Expr.Question, written.len);
    for (list, asked, blocks) |*to, question, block| to.* = .{ .asked = question, .body = block };
    return body.expr(type_, .{ .questions = list });
}

/// What every answer has to be, and not only what would help.
fn needs(body: *const Body, wanted: ?*const Type) ?*const Type {
    const type_ = wanted orelse return null;
    return if (body.insists or type_.is == .nothing) type_ else null;
}

/// The type that every answer becomes. When one of them gives nothing, so does the whole.
fn meet(body: *Body, arms: []const tree.Match.Arm, blocks: []Block, wanted: ?*const Type) Error!*const Type {
    if (wanted) |type_| return type_;

    var common: ?*const Expr = null;
    for (arms, blocks) |arm, block| {
        const value = block.value orelse if (block.leaves) continue else return body.plain(.nothing);
        if (value.type.is == .nothing) return body.plain(.nothing);
        if (value.type.is == .never) continue;
        const known = common orelse {
            common = value;
            continue;
        };
        const type_ = try values.commonType(body, known, value, arm.span);
        if (type_ != known.type) common = try body.expr(type_, known.is);
    }
    const type_ = (common orelse return body.plain(.never)).type;
    for (arms, blocks) |arm, *block| block.* = try values.fitBlock(body, block.*, type_, arm.span);
    return type_;
}

/// None at all for `else`.
fn patterns(body: *Body, arm: tree.Match.Arm, type_: *const Type) Error![]const Match.Pattern {
    const written = switch (arm.is) {
        .otherwise => return &.{},
        .question => |question| return body.fail(question.span, "wanted a case or a value", .{}),
        .cases => |cases| cases,
    };
    const found = try body.checker.arena.alloc(Match.Pattern, written.len);
    for (written, found) |each, *to| to.* = switch (each) {
        .case => |case| try casePattern(body, case.name, case.carries, type_, written.len > 1),
        .value => |value| if (type_.is == .maybe and value.is == .null)
            .missing
        else if (type_.present().is == .enumeration)
            return body.fail(value.span, "write only the name of the case", .{})
        else
            .{ .value = try values.settled(body, value, type_) },
        .range => |range| .{ .range = .{
            .from = try values.settled(body, range.from, type_),
            .to = try values.settled(body, range.to, type_),
            .reached = range.operator == .@"..=",
        } },
    };
    return found;
}

fn casePattern(body: *Body, name: tree.Name, carries: []const tree.Name, type_: *const Type, shares_answer: bool) Error!Match.Pattern {
    if (type_.present().is != .enumeration) {
        const is_name = carries.len == 0;
        if (!is_name) return body.fail(name.span, "{f} has no cases", .{type_});
        const constant: tree.Expr = .{ .span = name.span, .is = .{ .name = .{ .text = name.text, .types = &.{} } } };
        return .{ .value = try values.settled(body, &constant, type_) };
    }

    const enumeration = type_.present().is.enumeration;
    const index = enumeration.caseIndex(name.text) orelse
        return body.fail(name.span, "{f} has no .{s}{f}", .{ type_.present(), name.text, close.among(name.text, enumeration.cases) });
    const fields = enumeration.cases[index].carries;
    if (carries.len == 0) return .{ .case = .{ .index = index, .carries = &.{} } };
    if (shares_answer) return body.fail(name.span, "one answer for several cases cannot use what they carry", .{});
    if (carries.len != fields.len) return body.fail(name.span, "{s} carries {d} values, not {d}", .{ name.text, fields.len, carries.len });

    const locals = try body.checker.arena.alloc(?*Local, carries.len);
    for (carries, fields, locals) |carried, field, *local| {
        local.* = if (carried.isNobody()) null else try body.declare(carried, field.type, false);
    }
    return .{ .case = .{ .index = index, .carries = locals } };
}

fn needNewCases(body: *Body, earlier: []const Match.Arm, found: []const Match.Pattern, type_: *const Type, span: Span) Error!void {
    if (hasElse(earlier)) return body.fail(span, "else comes last", .{});
    if (type_.present().is != .enumeration) return;

    const cases = type_.present().is.enumeration.cases;
    for (found, 0..) |pattern, i| {
        const before: Match.Arm = .{ .patterns = found[0..i], .body = undefined };
        if (!answers(earlier, pattern) and !answers(&.{before}, pattern)) continue;
        return body.fail(span, "{s} has an answer already", .{if (pattern == .case) cases[pattern.case.index].name else "null"});
    }
    if (found.len > 0) return;
    if (type_.is == .maybe and !answers(earlier, .missing)) return;
    for (0..cases.len) |index| {
        if (!answersCase(earlier, index)) return;
    }
    return body.fail(span, "every case has an answer, so this never happens", .{});
}

fn hasElse(arms: []const Match.Arm) bool {
    for (arms) |arm| if (arm.patterns.len == 0) return true;
    return false;
}

fn needEveryCase(body: *Body, type_: *const Type, arms: []const Match.Arm, span: Span) Error!void {
    if (hasElse(arms)) return;
    var open: Open = .{};
    switch (type_.present().is) {
        .enumeration => |enumeration| for (enumeration.cases, 0..) |case, index| {
            if (!answersCase(arms, index)) try open.names.append(body.checker.arena, case.name);
        },
        .boolean => for ([_]bool{ true, false }) |value| {
            if (!answersBoolean(arms, value)) try open.names.append(body.checker.arena, if (value) "true" else "false");
        },
        else => return body.fail(span, "not every {f} has an answer, so this needs else", .{type_}),
    }
    if (type_.is == .maybe and !answers(arms, .missing)) try open.names.append(body.checker.arena, "null");
    if (open.names.items.len > 0) return body.fail(span, "{f} no answer", .{open});
}

/// `zero, two and many have`
pub const Open = struct {
    names: std.ArrayList([]const u8) = .empty,

    pub fn format(self: Open, out: *std.Io.Writer) std.Io.Writer.Error!void {
        const names = self.names.items;
        for (names, 0..) |name, i| {
            const before = if (i == 0) "" else if (i + 1 == names.len) " and " else ", ";
            try out.print("{s}{s}", .{ before, name });
        }
        try out.writeAll(if (names.len == 1) " has" else " have");
    }
};

fn answers(arms: []const Match.Arm, wanted: Match.Pattern) bool {
    if (wanted == .case) return answersCase(arms, wanted.case.index);
    for (arms) |arm| for (arm.patterns) |pattern| if (pattern == .missing) return true;
    return false;
}

fn answersCase(arms: []const Match.Arm, index: usize) bool {
    for (arms) |arm| for (arm.patterns) |pattern| {
        if (pattern == .case and pattern.case.index == index) return true;
    };
    return false;
}

fn says(of: *const Expr, value: bool) bool {
    return switch (of.is) {
        .convert => |inside| says(inside, value),
        .boolean => |boolean| boolean == value,
        else => false,
    };
}

fn answersBoolean(arms: []const Match.Arm, value: bool) bool {
    for (arms) |arm| for (arm.patterns) |pattern| {
        if (pattern == .value and says(pattern.value, value)) return true;
    };
    return false;
}
