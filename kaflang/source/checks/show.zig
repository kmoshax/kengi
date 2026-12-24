//! Writes a value the way it was understood, with every bracket.
const std = @import("std");
const tree = @import("../tree.zig");
const Expr = tree.Expr;
const Writer = std.Io.Writer;
const Error = Writer.Error;

pub fn expr(out: *Writer, e: *const Expr) Error!void {
    switch (e.is) {
        .whole => |n| try number(out, n.value, n.unit),
        .decimal => |n| try number(out, n.value, n.unit),
        .text => |pieces| {
            try out.writeByte('"');
            for (pieces) |p| switch (p) {
                .text => |t| for (t) |c| switch (c) {
                    '\n' => try out.writeAll("\\n"),
                    '"', '\\', '{', '}' => try out.print("\\{c}", .{c}),
                    else => try out.writeByte(c),
                },
                .code => |c| {
                    try out.writeByte('{');
                    try expr(out, c);
                    try out.writeByte('}');
                },
            };
            try out.writeByte('"');
        },
        .letter => |c| try out.print("'{u}'", .{c}),
        .boolean => |b| try out.print("{}", .{b}),
        .null, .self => try out.writeAll(@tagName(e.is)),
        .case => |name| try out.print(".{s}", .{name}),
        .name => |n| {
            try out.writeAll(n.text);
            try given(out, n.types);
        },
        .tuple => |t| {
            const group = t.values.len == 1 and t.values[0].name == null;
            if (group) try expr(out, t.values[0].value) else {
                try out.writeByte('(');
                try arguments(out, t.values);
                try out.writeByte(')');
            }
            if (t.unit.len > 0) try out.print("[{s}]", .{t.unit});
        },
        .list => |list| {
            try out.writeByte('[');
            for (list, 0..) |x, i| {
                if (i > 0) try out.writeAll(", ");
                try expr(out, x);
            }
            try out.writeByte(']');
        },
        .map => |pairs| {
            try out.writeAll(if (pairs.len == 0) "[:" else "[");
            for (pairs, 0..) |p, i| {
                if (i > 0) try out.writeAll(", ");
                try expr(out, p[0]);
                try out.writeAll(": ");
                try expr(out, p[1]);
            }
            try out.writeByte(']');
        },
        .member => |m| {
            try expr(out, m.of);
            try out.writeAll(if (m.maybe) "?." else ".");
            try out.writeAll(m.name.text);
            try given(out, m.types);
        },
        .call => |c| {
            try expr(out, c.of);
            try out.writeByte('(');
            try arguments(out, c.values);
            try out.writeAll(if (c.contents != null) ") {..}" else ")");
        },
        .index => |i| {
            try expr(out, i.of);
            try out.writeByte('[');
            try arguments(out, i.values);
            try out.writeByte(']');
        },
        .as => |a| {
            try out.writeByte('(');
            try expr(out, a.of);
            try out.writeAll(" as? ");
            try typed(out, a.type);
            try out.writeByte(')');
        },
        .two => |t| {
            try out.writeByte('(');
            try expr(out, t.a);
            try out.print(" {s} ", .{@tagName(t.operator)});
            try expr(out, t.b);
            try out.writeByte(')');
        },
        .not => |x| try sign(out, "!", x),
        .minus => |x| try sign(out, "-", x),
        .flip => |x| try sign(out, "~", x),
        .lend => |x| try sign(out, "&", x),
        .@"try", .wait => |x| {
            try out.print("{s}[", .{@tagName(e.is)});
            try expr(out, x);
            try out.writeByte(']');
        },
        .choice => |c| {
            try out.writeByte('(');
            try expr(out, c.condition);
            try out.writeAll(" ? ");
            try expr(out, c.yes);
            try out.writeAll(" : ");
            try expr(out, c.no);
            try out.writeByte(')');
        },
        .missing => |m| {
            try out.writeByte('(');
            try expr(out, m.of);
            try out.writeAll(" ?? ");
            try body(out, m.then);
            try out.writeByte(')');
        },
        .failed => |m| {
            try out.writeByte('(');
            try expr(out, m.of);
            try out.writeAll(" catch ");
            if (m.mistake) |n| try out.print("{s} ", .{n.text});
            try body(out, m.then);
            try out.writeByte(')');
        },
        .function => |f| {
            if (f.receives.len != 1) try out.writeByte('(');
            for (f.receives, 0..) |n, i| try out.print("{s}{s}", .{ if (i > 0) ", " else "", n.text });
            if (f.receives.len != 1) try out.writeByte(')');
            try out.writeAll(" => ");
            try body(out, f.body);
        },
        .match => |m| {
            try out.writeAll("match ");
            if (m.of) |of| {
                try expr(out, of);
                try out.writeByte(' ');
            }
            for (m.arms, 0..) |arm, i| {
                try out.writeAll(if (i == 0) "{ " else ", ");
                switch (arm.is) {
                    .otherwise => try out.writeAll("else"),
                    .question => |q| try expr(out, q),
                    .cases => |cases| for (cases, 0..) |c, j| {
                        if (j > 0) try out.writeAll(" or ");
                        try pattern(out, c);
                    },
                }
                try out.writeAll(" => ");
                try body(out, arm.body);
            }
            try out.writeAll(" }");
        },
        .leave => |l| {
            try out.writeAll(@tagName(l.how));
            if (l.value) |v| {
                try out.writeByte(' ');
                try expr(out, v);
            }
        },
    }
}

fn number(out: *Writer, value: anytype, unit: []const u8) Error!void {
    try out.print("{d}", .{value});
    if (unit.len > 0) try out.print("[{s}]", .{unit});
}

fn sign(out: *Writer, s: []const u8, e: *const Expr) Error!void {
    try out.print("({s}", .{s});
    try expr(out, e);
    try out.writeByte(')');
}

fn body(out: *Writer, b: tree.Body) Error!void {
    switch (b) {
        .block => try out.writeAll("{..}"),
        .value => |v| try expr(out, v),
    }
}

fn arguments(out: *Writer, list: []const tree.Argument) Error!void {
    for (list, 0..) |a, i| {
        if (i > 0) try out.writeAll(", ");
        if (a.name) |n| try out.print("{s}: ", .{n.text});
        try expr(out, a.value);
    }
}

fn pattern(out: *Writer, p: tree.Match.Pattern) Error!void {
    switch (p) {
        .case => |c| {
            try out.writeAll(c.name.text);
            for (c.carries, 0..) |n, i| try out.print("{s}{s}", .{ if (i > 0) ", " else "(", n.text });
            if (c.carries.len > 0) try out.writeByte(')');
        },
        .value => |v| try expr(out, v),
        .range => |r| {
            try expr(out, r.from);
            try out.writeAll(@tagName(r.operator));
            try expr(out, r.to);
        },
    }
}

fn given(out: *Writer, list: []const tree.Type.Of) Error!void {
    for (list, 0..) |of, i| {
        try out.writeAll(if (i > 0) ", " else "<");
        switch (of) {
            .type => |t| try typed(out, t),
            .number => |n| try expr(out, n),
        }
    }
    if (list.len > 0) try out.writeByte('>');
}

fn typed(out: *Writer, t: *const tree.Type) Error!void {
    switch (t.is) {
        .name => |n| {
            try out.writeAll(n.text);
            try given(out, n.of);
        },
        else => try out.writeAll(@tagName(t.is)),
    }
    if (t.maybe) try out.writeByte('?');
}
