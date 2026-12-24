//! Reads types: `[string: int]`, `vec3<m/s>?`, `fn(char) -> bool`.
const std = @import("std");
const tree = @import("../tree.zig");
const expressions = @import("expressions.zig");
const Reader = @import("reader.zig").Reader;
const Error = @import("reader.zig").Error;
const Type = tree.Type;

/// With `&`, `?` and `!`.
pub fn full(reader: *Reader) Error!*const Type {
    const from = reader.now().span.from;
    const lent = reader.eat(.@"&");
    var t = (try plain(reader)).*;
    t.lent = lent;
    if (reader.follows(.@"?")) {
        _ = reader.take();
        t.maybe = true;
    }
    if (reader.follows(.@"!")) {
        _ = reader.take();
        t.fails = if (reader.at(.name) and reader.sameLine()) .{ .with = try reader.bigName() } else .anyhow;
    }
    t.span = reader.since(from);
    return reader.keep(t);
}

pub fn plain(reader: *Reader) Error!*const Type {
    const from = reader.now().span.from;
    var t: Type = .{ .span = undefined, .is = undefined };
    switch (reader.now().tag) {
        .@"[" => {
            _ = reader.take();
            const of = try full(reader);
            t.is = if (reader.eat(.@":"))
                .{ .map = .{ .from = of, .to = try full(reader) } }
            else if (reader.eat(.@";"))
                .{ .array = .{ .of = of, .size = try expressions.expression(reader) } }
            else
                .{ .list = of };
            try reader.need(.@"]");
        },
        .@"(" => {
            _ = reader.take();
            const Part = @typeInfo(@FieldType(@FieldType(Type, "is"), "tuple")).pointer.child;
            const parts = try reader.list(Part, .@")", struct {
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
            _ = reader.take();
            try reader.need(.@"(");
            const receives = try reader.list(*const Type, .@")", full);
            t.is = .{ .function = .{ .receives = receives, .gives = if (reader.eat(.@"->")) try full(reader) else null } };
        },
        else => {
            _ = try reader.name();
            while (reader.eat(.@".")) _ = try reader.name();
            var name = reader.since(from);
            const of = try given(reader);
            while (reader.touches() and reader.atAny(&.{ .@"/", .@"*" })) {
                _ = reader.take();
                _ = try reader.name();
                name = reader.since(from);
            }
            t.is = .{ .name = .{ .text = reader.source.cut(name), .of = of } };
        },
    }
    t.span = reader.since(from);
    return reader.keep(t);
}

/// `<u8, 64>` after a name.
pub fn given(reader: *Reader) Error![]const Type.Of {
    if (!reader.follows(.@"<")) return &.{};
    _ = reader.take();
    return reader.list(Type.Of, .@">", struct {
        fn one(p: *Reader) Error!Type.Of {
            return if (p.at(.number)) .{ .number = try expressions.primary(p) } else .{ .type = try full(p) };
        }
    }.one);
}
