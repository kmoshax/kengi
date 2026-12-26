//! What is inside of a value, in the order in which it is worked out.
const code = @import("code.zig");
const Block = code.Block;
const Expr = code.Expr;
const Statement = code.Statement;

/// `visitor` has a function `value` and a function `block`, and may have one for each `statement`. None is asked to go
/// deeper.
pub fn ofValue(value: *const Expr, visitor: anytype) !void {
    switch (value.is) {
        .whole, .decimal, .text, .letter, .boolean, .null, .local, .before, .constant, .named, .everyone => {},

        .join, .make, .list, .together => |parts| try all(parts, visitor),
        .case => |case| try all(case.carries, visitor),
        .repeated => |repeated| try all(&.{ repeated.value, repeated.count }, visitor),
        .map => |pairs| for (pairs) |pair| try all(&pair, visitor),

        .field => |field| try visitor.value(field.of),
        .case_field => |field| try visitor.value(field.of),
        .inside_state => |state| try visitor.value(state.of),
        .in_state => |state| try visitor.value(state.of),
        .is_case => |case| try visitor.value(case.of),
        .crash, .fill, .sqrt, .abs, .not, .minus, .flip, .lend, .convert, .as, .attempt, .held, .remove => |inside| try visitor.value(inside),
        .round => |round| try visitor.value(round.value),
        .two => |two| try all(&.{ two.left, two.right }, visitor),
        .range => |range| try all(&.{ range.from, range.to }, visitor),
        .item => |item| try all(&.{ item.of, item.at }, visitor),
        .some => |some| try all(&.{ some.of, some.range.from, some.range.to }, visitor),
        .entry => |entry| {
            try all(&.{ entry.of, entry.key }, visitor);
            if (entry.default) |default| try visitor.value(default);
        },

        .call => |call| {
            if (call.self) |self| try visitor.value(self);
            try all(call.values, visitor);
        },
        .call_value => |call| {
            try visitor.value(call.of);
            try all(call.values, visitor);
        },
        .ask => |ask| {
            try visitor.value(ask.of);
            try all(ask.values, visitor);
        },
        .wait => |message| try ofMessage(message, visitor),
        .function => |function| try visitor.block(function.body),

        .choice => |choice| try all(&.{ choice.condition, choice.yes, choice.no }, visitor),
        .there => |there| try all(&.{ there.of, there.then }, visitor),
        .missing => |missing| {
            try visitor.value(missing.of);
            try visitor.block(missing.then);
        },
        .failed => |failed| {
            try visitor.value(failed.of);
            try visitor.block(failed.then);
        },
        .match => |match| {
            try visitor.value(match.of);
            for (match.arms) |arm| {
                for (arm.patterns) |pattern| switch (pattern) {
                    .case, .missing => {},
                    .value => |same| try visitor.value(same),
                    .range => |range| try all(&.{ range.from, range.to }, visitor),
                };
                try visitor.block(arm.body);
            }
        },
        .questions => |questions| for (questions) |question| {
            if (question.asked) |asked| try visitor.value(asked);
            try visitor.block(question.body);
        },
        .leave => |leave| try ofLeave(leave, visitor),
    }
}

pub fn ofBlock(block: Block, visitor: anytype) !void {
    const asks_statements = @hasDecl(@TypeOf(visitor.*), "statement");
    for (block.statements) |statement| try if (asks_statements) visitor.statement(statement) else ofStatement(statement, visitor);
    if (block.value) |value| try visitor.value(value);
}

pub fn ofStatement(statement: Statement, visitor: anytype) !void {
    switch (statement) {
        .local => |local| try visitor.value(local.value),
        .change => |change| {
            for (change.to) |to| if (to) |place| try visitor.value(place);
            try visitor.value(change.value);
        },
        .do, .later => |value| try visitor.value(value),
        .choice => |choice| {
            try visitor.value(choice.condition.value);
            try visitor.block(choice.then);
            try visitor.block(choice.otherwise);
        },
        .repeat => |repeat| {
            try visitor.value(repeat.condition.value);
            try visitor.block(repeat.body);
        },
        .count => |count| {
            try all(&.{ count.range.from, count.range.to }, visitor);
            try visitor.block(count.body);
        },
        .each => |each| {
            try visitor.value(each.of);
            try visitor.block(each.body);
        },
        .leave => |leave| try ofLeave(leave, visitor),
        .send => |message| try ofMessage(message, visitor),
    }
}

fn ofMessage(message: code.Message, visitor: anytype) !void {
    try visitor.value(message.to);
    try all(message.values, visitor);
}

fn ofLeave(leave: code.Leave, visitor: anytype) !void {
    switch (leave) {
        .@"break", .@"continue" => {},
        .@"return" => |value| if (value) |given| try visitor.value(given),
        .fail => |mistake| try visitor.value(mistake),
    }
}

fn all(values: []const *const Expr, visitor: anytype) !void {
    for (values) |value| try visitor.value(value);
}
