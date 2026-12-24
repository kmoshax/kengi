//! Reads types: `[string: int]`, `vec3<m/s>?`, `fn(char) -> bool`.
const std = @import("std");
const tree = @import("../tree.zig");
const reader = @import("reader.zig");
const expressions = @import("expressions.zig");
const Reader = reader.Reader;
const Error = reader.Error;
const Type = tree.Type;

/// With `&`, `?` and `!`.
pub fn full(r: *Reader) Error!*const Type {
    const from = r.now().span.from;
    const lent = r.eat(.@"&");
    var t = (try plain(r)).*;
    t.lent = lent;
    if (r.follows(.@"?")) {
        _ = r.take();
        t.maybe = true;
    }
    if (r.follows(.@"!")) {
        _ = r.take();
        t.fails = if (r.at(.name) and r.sameLine()) .{ .with = try r.bigName() } else .anyhow;
    }
    t.span = r.since(from);
    return r.keep(t);
}

pub fn plain(r: *Reader) Error!*const Type {
    const from = r.now().span.from;
    var t: Type = .{ .span = undefined, .is = undefined };
    switch (r.now().tag) {
        .@"[" => {
            _ = r.take();
            const of = try full(r);
            t.is = if (r.eat(.@":"))
                .{ .map = .{ .from = of, .to = try full(r) } }
            else if (r.eat(.@";"))
                .{ .array = .{ .of = of, .size = try expressions.expression(r) } }
            else
                .{ .list = of };
            try r.need(.@"]");
        },
        .@"(" => {
            _ = r.take();
            const Part = @typeInfo(@FieldType(@FieldType(Type, "is"), "tuple")).pointer.child;
            const parts = try r.list(Part, .@")", struct {
                fn part(p: *Reader) Error!Part {
                    if (!p.at(.name) or p.next().tag != .@":") return .{ .name = null, .type = try full(p) };
                    const name = try p.smallName();
                    try p.need(.@":");
                    return .{ .name = name, .type = try full(p) };
                }
            }.part);
            if (parts.len == 1) return parts[0].type;
            t.is = .{ .tuple = parts };
        },
        .@"fn" => {
            _ = r.take();
            try r.need(.@"(");
            const receives = try r.list(*const Type, .@")", full);
            t.is = .{ .function = .{ .receives = receives, .gives = if (r.eat(.@"->")) try full(r) else null } };
        },
        else => {
            _ = try r.name();
            while (r.eat(.@".")) _ = try r.name();
            var name = r.since(from);
            const of = try given(r);
            while (r.touches() and r.atAny(&.{ .@"/", .@"*" })) {
                _ = r.take();
                _ = try r.name();
                name = r.since(from);
            }
            t.is = .{ .name = .{ .text = r.source.cut(name), .of = of } };
        },
    }
    t.span = r.since(from);
    return r.keep(t);
}

/// `<u8, 64>` after a name.
pub fn given(r: *Reader) Error![]const Type.Of {
    if (!r.follows(.@"<")) return &.{};
    _ = r.take();
    return r.list(Type.Of, .@">", struct {
        fn one(p: *Reader) Error!Type.Of {
            return if (p.at(.number)) .{ .number = try expressions.primary(p) } else .{ .type = try full(p) };
        }
    }.one);
}
