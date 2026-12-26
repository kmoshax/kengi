//! Writes a value the way it was understood, with every bracket.
const std = @import("std");
const tree = @import("../tree.zig");
const Expr = tree.Expr;
const Writer = std.Io.Writer;
const Error = Writer.Error;

pub fn expression(out: *Writer, shown: *const Expr) Error!void {
    switch (shown.is) {
        .whole => |whole| try number(out, whole.value, whole.unit),
        .decimal => |decimal| try number(out, std.fmt.parseFloat(f64, decimal.digits) catch unreachable, decimal.unit),
        .text => |pieces| try text(out, pieces),
        .letter => |letter| try out.print("'{u}'", .{letter}),
        .boolean => |boolean| try out.print("{}", .{boolean}),
        .null, .self => try out.writeAll(@tagName(shown.is)),
        .case => |name| try out.print(".{s}", .{name}),
        .name => |name| {
            try out.writeAll(name.text);
            try givenTypes(out, name.types);
        },
        .tuple => |tuple| {
            const is_group = tuple.values.len == 1 and tuple.values[0].name == null;
            if (is_group) try expression(out, tuple.values[0].value) else try arguments(out, "(", tuple.values, ")");
            if (tuple.unit.len > 0) try out.print("[{s}]", .{tuple.unit});
        },
        .list => |values| try list(out, values),
        .repeated => |repeated| {
            try out.writeByte('[');
            try expression(out, repeated.value);
            try out.writeAll("; ");
            try expression(out, repeated.count);
            try out.writeByte(']');
        },
        .map => |pairs| try map(out, pairs),
        .member => |member| {
            try expression(out, member.of);
            try out.writeAll(if (member.maybe) "?." else ".");
            try out.writeAll(member.name.text);
            try givenTypes(out, member.types);
        },
        .call => |call| {
            try expression(out, call.of);
            try arguments(out, "(", call.values, if (call.contents != null) ") {..}" else ")");
        },
        .index => |index| {
            try expression(out, index.of);
            try arguments(out, "[", index.values, "]");
        },
        .as => |as| {
            try out.writeByte('(');
            try expression(out, as.of);
            try out.writeAll(" as? ");
            try typeName(out, as.type);
            try out.writeByte(')');
        },
        .two => |two| {
            try out.writeByte('(');
            try expression(out, two.left);
            try out.print(" {s} ", .{@tagName(two.operator)});
            try expression(out, two.right);
            try out.writeByte(')');
        },
        .not => |of| try signed(out, "!", of),
        .minus => |of| try signed(out, "-", of),
        .flip => |of| try signed(out, "~", of),
        .lend => |of| try signed(out, "&", of),
        .@"try", .wait => |of| {
            try out.print("{s}[", .{@tagName(shown.is)});
            try expression(out, of);
            try out.writeByte(']');
        },
        .choice => |choice| {
            try out.writeByte('(');
            try expression(out, choice.condition);
            try out.writeAll(" ? ");
            try expression(out, choice.yes);
            try out.writeAll(" : ");
            try expression(out, choice.no);
            try out.writeByte(')');
        },
        .missing => |missing| {
            try out.writeByte('(');
            try expression(out, missing.of);
            try out.writeAll(" ?? ");
            try body(out, missing.then);
            try out.writeByte(')');
        },
        .failed => |failed| {
            try out.writeByte('(');
            try expression(out, failed.of);
            try out.writeAll(" catch ");
            if (failed.mistake) |mistake| try out.print("{s} ", .{mistake.text});
            try body(out, failed.then);
            try out.writeByte(')');
        },
        .function => |function| {
            const has_brackets = function.receives.len != 1;
            if (has_brackets) try out.writeByte('(');
            try names(out, function.receives);
            if (has_brackets) try out.writeByte(')');
            try out.writeAll(" => ");
            try body(out, function.body);
        },
        .match => |shown_match| try match(out, shown_match),
        .leave => |leave| {
            try out.writeAll(@tagName(leave.how));
            if (leave.value) |value| {
                try out.writeByte(' ');
                try expression(out, value);
            }
        },
    }
}

fn number(out: *Writer, value: anytype, unit: []const u8) Error!void {
    try out.print("{d}", .{value});
    if (unit.len > 0) try out.print("[{s}]", .{unit});
}

fn text(out: *Writer, pieces: []const Expr.Piece) Error!void {
    try out.writeByte('"');
    for (pieces) |piece| switch (piece) {
        .text => |plain| for (plain) |byte| switch (byte) {
            '\n' => try out.writeAll("\\n"),
            '"', '\\', '{', '}' => try out.print("\\{c}", .{byte}),
            else => try out.writeByte(byte),
        },
        .code => |code| {
            try out.writeByte('{');
            try expression(out, code);
            try out.writeByte('}');
        },
    };
    try out.writeByte('"');
}

fn list(out: *Writer, values: []const *const Expr) Error!void {
    try out.writeByte('[');
    for (values, 0..) |value, i| {
        if (i > 0) try out.writeAll(", ");
        try expression(out, value);
    }
    try out.writeByte(']');
}

fn map(out: *Writer, pairs: []const [2]*const Expr) Error!void {
    try out.writeAll(if (pairs.len == 0) "[:" else "[");
    for (pairs, 0..) |pair, i| {
        const key, const value = pair;
        if (i > 0) try out.writeAll(", ");
        try expression(out, key);
        try out.writeAll(": ");
        try expression(out, value);
    }
    try out.writeByte(']');
}

fn signed(out: *Writer, sign: []const u8, of: *const Expr) Error!void {
    try out.print("({s}", .{sign});
    try expression(out, of);
    try out.writeByte(')');
}

fn body(out: *Writer, shown: tree.Body) Error!void {
    switch (shown) {
        .block => try out.writeAll("{..}"),
        .value => |value| try expression(out, value),
    }
}

fn arguments(out: *Writer, open: []const u8, given: []const tree.Argument, close: []const u8) Error!void {
    try out.writeAll(open);
    for (given, 0..) |argument, i| {
        if (i > 0) try out.writeAll(", ");
        if (argument.name) |name| try out.print("{s}: ", .{name.text});
        try expression(out, argument.value);
    }
    try out.writeAll(close);
}

fn names(out: *Writer, shown: []const tree.Name) Error!void {
    for (shown, 0..) |name, i| {
        if (i > 0) try out.writeAll(", ");
        try out.writeAll(name.text);
    }
}

fn match(out: *Writer, shown: tree.Match) Error!void {
    try out.writeAll("match ");
    if (shown.of) |of| {
        try expression(out, of);
        try out.writeByte(' ');
    }

    for (shown.arms, 0..) |arm, i| {
        try out.writeAll(if (i == 0) "{ " else ", ");
        switch (arm.is) {
            .otherwise => try out.writeAll("else"),
            .question => |question| try expression(out, question),
            .cases => |patterns| for (patterns, 0..) |one, j| {
                if (j > 0) try out.writeAll(" or ");
                try pattern(out, one);
            },
        }
        try out.writeAll(" => ");
        try body(out, arm.body);
    }
    try out.writeAll(" }");
}

fn pattern(out: *Writer, shown: tree.Match.Pattern) Error!void {
    switch (shown) {
        .case => |case| {
            try out.writeAll(case.name.text);
            if (case.carries.len == 0) return;
            try out.writeByte('(');
            try names(out, case.carries);
            try out.writeByte(')');
        },
        .value => |value| try expression(out, value),
        .range => |range| {
            try expression(out, range.from);
            try out.writeAll(@tagName(range.operator));
            try expression(out, range.to);
        },
    }
}

fn givenTypes(out: *Writer, given: []const tree.Type.Of) Error!void {
    if (given.len == 0) return;
    for (given, 0..) |of, i| {
        try out.writeAll(if (i > 0) ", " else "<");
        switch (of) {
            .type => |given_type| try typeName(out, given_type),
            .number => |value| try expression(out, value),
        }
    }
    try out.writeByte('>');
}

fn typeName(out: *Writer, shown: *const tree.Type) Error!void {
    switch (shown.is) {
        .name => |name| {
            try out.writeAll(name.text);
            try givenTypes(out, name.of);
        },
        else => try out.writeAll(@tagName(shown.is)),
    }
    if (shown.maybe) try out.writeByte('?');
}
