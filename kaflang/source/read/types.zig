//! Reads types: `[string: int]`, `vec3<m/s>?`, `fn(char) -> bool`.
const std = @import("std");
const tree = @import("../tree.zig");
const expressions = @import("expressions.zig");
const simple = @import("simple.zig");
const Reader = @import("reader.zig").Reader;
const Error = @import("reader.zig").Error;
const Type = tree.Type;

/// With `&`, `?` and `!`.
pub fn full(reader: *Reader) Error!*const Type {
    const from = reader.now().span.from;
    const lent = reader.eat(.@"&");
    var found = (try plain(reader)).*;
    found.lent = lent;

    if (reader.follows(.@"?")) {
        _ = reader.take();
        found.maybe = true;
    }
    if (reader.follows(.@"!")) {
        _ = reader.take();
        found.fails = if (reader.follows(.name)) .{ .with = try reader.bigName() } else .anyhow;
    }

    found.span = reader.since(from);
    return reader.keep(found);
}

pub fn plain(reader: *Reader) Error!*const Type {
    const depth = reader.depth;
    defer reader.depth = depth;
    try reader.goDeeper();

    const from = reader.now().span.from;
    const is: Type.Is = switch (reader.now().tag) {
        .@"[" => try listMapOrArray(reader),
        .@"(" => blk: {
            _ = reader.take();
            const parts = try reader.list(Type.Part, .@")", tuplePart);
            const is_group = parts.len == 1;
            if (is_group) return parts[0].type;
            break :blk .{ .tuple = parts };
        },
        .@"fn" => try function(reader),
        else => try named(reader),
    };
    return reader.keep(Type{ .span = reader.since(from), .is = is });
}

/// `[T]`, `[K: V]` or `[T; 64]`
fn listMapOrArray(reader: *Reader) Error!Type.Is {
    _ = reader.take();
    const of = try full(reader);
    const is: Type.Is = if (reader.eat(.@":"))
        .{ .map = .{ .from = of, .to = try full(reader) } }
    else if (reader.eat(.@";"))
        .{ .array = .{ .of = of, .size = try expressions.expression(reader) } }
    else
        .{ .list = of };
    try reader.need(.@"]");
    return is;
}

fn tuplePart(reader: *Reader) Error!Type.Part {
    const has_name = reader.at(.name) and reader.next().tag == .@":";
    if (!has_name) return .{ .name = null, .type = try full(reader) };

    const name = try reader.smallName();
    try reader.need(.@":");
    return .{ .name = name, .type = try full(reader) };
}

fn function(reader: *Reader) Error!Type.Is {
    _ = reader.take();
    try reader.need(.@"(");
    const receives = try reader.list(*const Type, .@")", full);
    const gives = if (reader.eat(.@"->")) try full(reader) else null;
    return .{ .function = .{ .receives = receives, .gives = gives } };
}

/// `Circle`, `files.Path`, `Ring<u8, 64>` or `m/s`
fn named(reader: *Reader) Error!Type.Is {
    const from = reader.now().span.from;
    _ = try reader.name();
    while (reader.eat(.@".")) _ = try reader.name();
    var name = reader.since(from);
    const of = try given(reader);

    while (reader.touches() and reader.atAny(&.{ .@"/", .@"*" })) {
        _ = reader.take();
        _ = try reader.name();
        name = reader.since(from);
    }
    return .{ .name = .{ .text = reader.source.cut(name), .of = of } };
}

/// `<u8, 64>` after a name.
pub fn given(reader: *Reader) Error![]const Type.Of {
    if (!reader.follows(.@"<")) return &.{};
    _ = reader.take();
    return reader.list(Type.Of, .@">", typeOrNumber);
}

fn typeOrNumber(reader: *Reader) Error!Type.Of {
    if (reader.at(.number)) return .{ .number = try simple.value(reader) };
    return .{ .type = try full(reader) };
}
