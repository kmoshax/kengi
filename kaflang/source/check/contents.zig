//! What stands in the braces behind a call: `group("tools") { ... }`. It becomes a function, and the last thing that the
//! call receives. Where that is only lent, as in `contents: &fn()`, it runs before the call ends. So it is like any other
//! block, and may change what is around it. Where it is kept, it has copies. The same goes for `n => n * 2` in the brackets.
const std = @import("std");
const tree = @import("../tree.zig");
const changes = @import("changes.zig");
const failing = @import("failing.zig");
const program = @import("program.zig");
const values = @import("values.zig");
const Body = @import("body.zig").Body;
const Error = @import("checker.zig").Error;
const Expr = @import("code.zig").Expr;
const Local = program.Local;
const Span = @import("../source.zig").Span;
const Type = @import("types.zig").Type;

/// The call as if its contents stood between its brackets.
pub fn inBrackets(body: *Body, call: @FieldType(tree.Expr.Is, "call"), span: Span) Error![]const tree.Argument {
    const contents = call.contents orelse return call.values;
    const function = try body.checker.new(tree.Expr{ .span = span, .is = .{ .function = .{ .receives = &.{}, .body = .{ .block = contents } } } });
    return std.mem.concat(body.checker.arena, tree.Argument, &.{ call.values, &.{.{ .name = null, .value = function, .is_contents = true }} });
}

pub fn needPlace(body: *Body, type_: ?*const Type, span: Span) Error!void {
    if (type_) |wanted| if (wanted.present().is == .function) {
        const function = wanted.present().is.function;
        if (function.receives.len == 0 and function.gives.is == .nothing) return;
    };
    return body.fail(span, "this takes no contents. For that, the last thing it receives has to be a fn()", .{});
}

/// Contents that somebody keeps.
pub fn kept(body: *Body, written: *const tree.Expr, type_: *const Type) Error!*const Expr {
    const function = try values.innerFunction(body, .{ .inside = written.is.function.body, .gives = try body.plain(.nothing), .is_contents = true, .span = written.span });
    return @import("fit.zig").fit(body, function, type_, written.span);
}

/// What is given to somebody who only calls it.
pub fn lent(body: *Body, given: *const tree.Argument, type_: *const Type) Error!*const Expr {
    const written = given.value;
    if (written.is == .function) return writtenHere(body, given, type_.is.function);
    if (written.is != .lend) return declared(body, written, type_);

    const inside = written.is.lend;
    try needNoSign(body, written);
    if (lentBefore(body, written)) |local| {
        const same = try onlyCalled(body, local, inside.span);
        try changes.needContents(body, written.span);
        return fitting(body, same, type_, written.span);
    }
    const function = try values.adapted(body, inside, type_);
    if (function.is == .named) return body.fail(written.span, "everybody has this function, so it is given without &", .{});
    return fitting(body, function, type_, inside.span);
}

/// `words.map(plain)`: what is declared holds nothing, and nobody could change it.
fn declared(body: *Body, written: *const tree.Expr, type_: *const Type) Error!*const Expr {
    const function = try values.adapted(body, written, type_);
    if (function.is != .named) return body.fail(written.span, "this is only lent to the function, so write & before it", .{});
    return fitting(body, function, type_, written.span);
}

/// `&change`, where `change` was only lent to this function too.
pub fn lentBefore(body: *const Body, written: *const tree.Expr) ?*Local {
    if (written.is != .lend or written.is.lend.is != .name) return null;
    const local = body.known(written.is.lend.is.name.text) orelse return null;
    return if (local.is_only_called) local else null;
}

/// It may also fail, and then the function that it is lent to hands that on.
fn fitting(body: *Body, function: *const Expr, type_: *const Type, span: Span) Error!*const Expr {
    return if (failing.isLike(function.type, type_)) function else @import("fit.zig").fit(body, function, type_, span);
}

/// `map(&(n => n * 2))` would say something that is always so.
pub fn needNoSign(body: *Body, written: *const tree.Expr) Error!void {
    if (written.is != .lend or withoutBrackets(written.is.lend).is != .function) return;
    return body.fail(written.span, "nobody else has this function, so it is lent without &", .{});
}

fn withoutBrackets(written: *const tree.Expr) *const tree.Expr {
    const is_group = written.is == .tuple and written.is.tuple.values.len == 1;
    return if (is_group) withoutBrackets(written.is.tuple.values[0].value) else written;
}

/// It has no other owner, so nobody has to be told that it is only lent.
fn writtenHere(body: *Body, given: *const tree.Argument, wanted: @FieldType(Type.Is, "function")) Error!*const Expr {
    const function = given.value.is.function;
    return values.innerFunction(body, .{
        .receives = function.receives,
        .types = wanted.receives,
        .inside = function.body,
        .gives = wanted.gives,
        .is_contents = given.is_contents,
        .is_lent = true,
        .span = given.value.span,
    });
}

pub fn isWrittenHere(value: *const Expr) bool {
    return value.is == .function and value.is.function.is_lent;
}

/// Whether it runs while the call does that it is given to, and nobody keeps it.
pub fn isLent(value: *const Expr) bool {
    return isWrittenHere(value) or (value.is == .local and value.is.local.is_only_called);
}

pub fn whatIsWrittenHere(value: *const Expr) ?changes.Contents.Inside {
    return if (isWrittenHere(value)) .{ .changes = value.is.function.changes, .first_id = value.is.function.first_id } else null;
}

/// Something that was lent, to call it or to lend it on.
pub fn onlyCalled(body: *Body, local: *Local, span: Span) Error!*const Expr {
    _ = try body.use(local.name);
    if (body.isCopied(local)) return body.fail(span, "{s} is only lent, so nothing can keep it", .{local.name});
    return body.expr(local.type, .{ .local = local });
}
