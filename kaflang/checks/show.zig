//! Writes a value the way it was understood, with every bracket.
const std = @import("std");
const tree = @import("../tree.zig");
const Expr = tree.Expr;
const Writer = std.Io.Writer;
const Error = Writer.Error;

pub fn expr(w: *Writer, e: *const Expr) Error!void {
    switch (e.is) {
        .whole => |n| try number(w, n.value, n.unit),
        .decimal => |n| try number(w, n.value, n.unit),
        .text => |pieces| {
            try w.writeByte('"');
            for (pieces) |p| switch (p) {
                .text => |t| for (t) |c| switch (c) {
                    '\n' => try w.writeAll("\\n"),
                    '"', '\\', '{', '}' => try w.print("\\{c}", .{c}),
                    else => try w.writeByte(c),
                },
                .code => |c| {
                    try w.writeByte('{');
                    try expr(w, c);
                    try w.writeByte('}');
                },
            };
            try w.writeByte('"');
        },
        .letter => |c| try w.print("'{u}'", .{c}),
        .color => |c| try w.print("#{X:0>2}{X:0>2}{X:0>2}", .{ c[0], c[1], c[2] }),
        .boolean => |b| try w.print("{}", .{b}),
        .null, .self => try w.writeAll(@tagName(e.is)),
        .case => |name| try w.print(".{s}", .{name}),
        .name => |n| {
            try w.writeAll(n.text);
            try given(w, n.types);
        },
        .tuple => |t| {
            const group = t.values.len == 1 and t.values[0].name == null;
            if (group) try expr(w, t.values[0].value) else {
                try w.writeByte('(');
                try arguments(w, t.values);
                try w.writeByte(')');
            }
            if (t.unit.len > 0) try w.print("[{s}]", .{t.unit});
        },
        .list => |list| {
            try w.writeByte('[');
            for (list, 0..) |x, i| {
                if (i > 0) try w.writeAll(", ");
                try expr(w, x);
            }
            try w.writeByte(']');
        },
        .map => |pairs| {
            try w.writeAll(if (pairs.len == 0) "[:" else "[");
            for (pairs, 0..) |p, i| {
                if (i > 0) try w.writeAll(", ");
                try expr(w, p[0]);
                try w.writeAll(": ");
                try expr(w, p[1]);
            }
            try w.writeByte(']');
        },
        .member => |m| {
            try expr(w, m.of);
            try w.writeAll(if (m.maybe) "?." else ".");
            try w.writeAll(m.name.text);
            try given(w, m.types);
        },
        .call => |c| {
            try expr(w, c.of);
            try w.writeByte('(');
            try arguments(w, c.values);
            try w.writeAll(if (c.contents != null) ") {..}" else ")");
        },
        .index => |i| {
            try expr(w, i.of);
            try w.writeByte('[');
            try arguments(w, i.values);
            try w.writeByte(']');
        },
        .as => |a| {
            try w.writeByte('(');
            try expr(w, a.of);
            try w.writeAll(" as? ");
            try typed(w, a.type);
            try w.writeByte(')');
        },
        .two => |t| {
            try w.writeByte('(');
            try expr(w, t.a);
            try w.print(" {s} ", .{@tagName(t.operator)});
            try expr(w, t.b);
            try w.writeByte(')');
        },
        .not => |x| try sign(w, "!", x),
        .minus => |x| try sign(w, "-", x),
        .flip => |x| try sign(w, "~", x),
        .lend => |x| try sign(w, "&", x),
        .@"try", .wait => |x| {
            try w.print("{s}[", .{@tagName(e.is)});
            try expr(w, x);
            try w.writeByte(']');
        },
        .choice => |c| {
            try w.writeByte('(');
            try expr(w, c.condition);
            try w.writeAll(" ? ");
            try expr(w, c.yes);
            try w.writeAll(" : ");
            try expr(w, c.no);
            try w.writeByte(')');
        },
        .missing => |m| {
            try w.writeByte('(');
            try expr(w, m.of);
            try w.writeAll(" ?? ");
            try body(w, m.then);
            try w.writeByte(')');
        },
        .failed => |m| {
            try w.writeByte('(');
            try expr(w, m.of);
            try w.writeAll(" catch ");
            if (m.mistake) |n| try w.print("{s} ", .{n.text});
            try body(w, m.then);
            try w.writeByte(')');
        },
        .function => |f| {
            if (f.receives.len != 1) try w.writeByte('(');
            for (f.receives, 0..) |n, i| try w.print("{s}{s}", .{ if (i > 0) ", " else "", n.text });
            if (f.receives.len != 1) try w.writeByte(')');
            try w.writeAll(" => ");
            try body(w, f.body);
        },
        .match => |m| {
            try w.writeAll("match ");
            if (m.of) |of| {
                try expr(w, of);
                try w.writeByte(' ');
            }
            for (m.arms, 0..) |arm, i| {
                try w.writeAll(if (i == 0) "{ " else ", ");
                switch (arm.is) {
                    .otherwise => try w.writeAll("else"),
                    .question => |q| try expr(w, q),
                    .cases => |cases| for (cases, 0..) |c, j| {
                        if (j > 0) try w.writeAll(" or ");
                        try pattern(w, c);
                    },
                }
                try w.writeAll(" => ");
                try body(w, arm.body);
            }
            try w.writeAll(" }");
        },
        .leave => |l| {
            try w.writeAll(@tagName(l.how));
            if (l.value) |v| {
                try w.writeByte(' ');
                try expr(w, v);
            }
        },
    }
}

fn number(w: *Writer, value: anytype, unit: []const u8) Error!void {
    try w.print("{d}", .{value});
    if (unit.len > 0) try w.print("[{s}]", .{unit});
}
fn sign(w: *Writer, s: []const u8, e: *const Expr) Error!void {
    try w.print("({s}", .{s});
    try expr(w, e);
    try w.writeByte(')');
}
fn body(w: *Writer, b: tree.Body) Error!void {
    switch (b) {
        .block => try w.writeAll("{..}"),
        .value => |v| try expr(w, v),
    }
}
fn arguments(w: *Writer, list: []const tree.Argument) Error!void {
    for (list, 0..) |a, i| {
        if (i > 0) try w.writeAll(", ");
        if (a.name) |n| try w.print("{s}: ", .{n.text});
        try expr(w, a.value);
    }
}
fn pattern(w: *Writer, p: tree.Match.Pattern) Error!void {
    switch (p) {
        .case => |c| {
            try w.writeAll(c.name.text);
            for (c.carries, 0..) |n, i| try w.print("{s}{s}", .{ if (i > 0) ", " else "(", n.text });
            if (c.carries.len > 0) try w.writeByte(')');
        },
        .value => |v| try expr(w, v),
        .range => |r| {
            try expr(w, r.from);
            try w.writeAll(@tagName(r.operator));
            try expr(w, r.to);
        },
    }
}
fn given(w: *Writer, list: []const tree.Type.Of) Error!void {
    for (list, 0..) |of, i| {
        try w.writeAll(if (i > 0) ", " else "<");
        switch (of) {
            .type => |t| try typed(w, t),
            .number => |n| try expr(w, n),
        }
    }
    if (list.len > 0) try w.writeByte('>');
}
fn typed(w: *Writer, t: *const tree.Type) Error!void {
    switch (t.is) {
        .name => |n| {
            try w.writeAll(n.text);
            try given(w, n.of);
        },
        else => try w.writeAll(@tagName(t.is)),
    }
    if (t.maybe) try w.writeByte('?');
}
