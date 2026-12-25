//! What stands in the braces behind a call: `group("tools") { ... }`. It becomes a function, and the last thing that the
//! call receives. Where that is only lent, as in `contents: &fn()`, it runs before the call ends. So it is like any other
//! block, and may change what is around it. Where it is kept, it has copies.
const std = @import("std");
const tree = @import("../tree.zig");
const changes = @import("changes.zig");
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
    if (given.is_contents) {
        return values.innerFunction(body, .{ .inside = written.is.function.body, .gives = type_.is.function.gives, .is_contents = true, .is_lent = true, .span = written.span });
    }
    if (written.is != .lend) return body.fail(written.span, "this is only lent to the function, so write & before it", .{});

    const inside = written.is.lend;
    if (inside.is == .name) if (body.known(inside.is.name.text)) |local| if (local.is_only_called) {
        const same = try onlyCalled(body, local, inside.span);
        try changes.needContents(body, written.span);
        return @import("fit.zig").fit(body, same, type_, written.span);
    };
    return values.settled(body, inside, type_);
}

/// Something that was lent, to call it or to lend it on.
pub fn onlyCalled(body: *Body, local: *Local, span: Span) Error!*const Expr {
    _ = try body.use(local.name);
    if (body.isCopied(local)) return body.fail(span, "{s} is only lent, so nothing can keep it", .{local.name});
    return body.expr(local.type, .{ .local = local });
}
