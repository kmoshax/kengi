//! Functions inside functions. Each is a function like all others, which also receives what it uses from around it: as that
//! is when it is called. `self` is the same as around it.
const std = @import("std");
const tree = @import("../tree.zig");
const changes = @import("changes.zig");
const contents = @import("contents.zig");
const functions = @import("functions.zig");
const program = @import("program.zig");
const values = @import("values.zig");
const Body = @import("body.zig").Body;
const Error = @import("checker.zig").Error;
const Expr = @import("code.zig").Expr;
const Function = program.Function;
const Local = program.Local;
const Mentioned = @import("mentioned.zig").Mentioned;
const Span = @import("../source.zig").Span;
const Through = @import("failing.zig").Through;

/// Its name is known from here to the end of the block.
pub fn declare(body: *Body, written: *const tree.Function) Error!void {
    const checker = body.checker;
    if (written.generics.len > 0) return body.fail(written.name.span, "a function inside of another one has no types of its own, so write this one outside", .{});

    const around = body.function;
    const function = try checker.new(Function{
        .name = written.name.text,
        .id = checker.newId(),
        .declared = .{ .function = written },
        .scope = body.scope,
        .progress = .started,
        .owner = if (around) |outer| outer.owner else null,
    });
    if (around) |outer| if (outer.self) |self| {
        function.self = try inside(body, self);
        function.self.?.lent = true;
    };

    const name = try body.declare(written.name, try body.plain(.nothing), false);
    name.function = function;
    function.around = try whatItUses(body, written);
    function.through = try Through.ofAround(body, function.around.?, written.name.span);
    try functions.readSignature(checker, function, written);
    name.type = try functions.typeOf(checker, function);
    try functions.finish(checker, function);
}

fn whatItUses(body: *Body, written: *const tree.Function) Error!Function.Around {
    const arena = body.checker.arena;
    var mentioned: Mentioned = .{ .arena = arena };
    try mentioned.add(written.*);

    var named: std.StringArrayHashMapUnmanaged(void) = .empty;
    var others: std.ArrayList(*Local) = .empty;
    for (body.locals.items) |local| if (mentioned.names.contains(local.name) or isIt(local, written)) {
        const other = local.function orelse {
            if (!local.using) try named.put(arena, local.name, {});
            continue;
        };
        try others.append(arena, local);
        if (isIt(local, written)) continue;
        // Whoever calls it has to give it what it uses.
        for (other.around.?.receives) |received| if (!received.local.using) try named.put(arena, received.local.name, {});
    };

    var receives: std.ArrayList(Function.Received) = .empty;
    for (body.used.items) |local| try receives.append(arena, .{ .local = try inside(body, local) });
    for (named.keys()) |name| try receives.append(arena, .{ .local = try inside(body, body.known(name).?) });
    return .{ .receives = receives.items, .functions = others.items, .names = try namesHere(body) };
}

fn namesHere(body: *Body) Error![]const []const u8 {
    const arena = body.checker.arena;
    var found: std.ArrayList([]const u8) = .empty;
    for (body.locals.items) |local| try found.append(arena, local.name);
    if (body.function) |function| if (function.around) |around| try found.appendSlice(arena, around.names);
    return found.items;
}

/// Nobody can hide these, so they were looked at where they were made.
pub fn enter(body: *Body, around: Function.Around) Error!void {
    const arena = body.checker.arena;
    for (around.receives) |received| {
        if (received.local.name.len > 0) try body.locals.append(arena, received.local);
        if (received.local.using) try body.used.append(arena, received.local);
    }
    try body.locals.appendSlice(arena, around.functions);
}

fn isIt(local: *const Local, written: *const tree.Function) bool {
    const function = local.function orelse return false;
    return function.declared.function == written;
}

/// As the function inside sees it.
fn inside(body: *Body, local: *const Local) Error!*Local {
    return body.checker.new(Local{
        .name = local.name,
        .id = body.checker.newId(),
        .type = local.type,
        .span = local.span,
        .using = local.using,
        .is_only_called = local.is_only_called,
        .hands_on = local.hands_on,
        .outside = true,
    });
}

/// What it receives behind everything that is written in the call.
pub fn given(body: *Body, function: *const Function, span: Span) Error![]const *const Expr {
    const around = function.around orelse return &.{};
    const found = try body.checker.arena.alloc(*const Expr, around.receives.len);
    for (around.receives, found, 0..) |received, *to, i| {
        const is_used = received.local.using;
        const local = if (is_used) body.used.items[i] else (try body.use(received.local.name)).?;
        if (is_used) try body.useReceived(local);
        if (local.is_only_called) try changes.needContents(body, span);
        to.* = if (local.is_only_called) try contents.onlyCalled(body, local, span) else try body.expr(local.type, .{ .local = local });
    }
    return found;
}

/// `names.map(shout)`. Somebody may keep it, so it takes copies of what it uses, like `name => shout(name)`.
pub fn asValue(body: *Body, function: *const Function, span: Span) Error!*const Expr {
    const checker = body.checker;
    const written = function.declared.function;
    const receives = try checker.arena.alloc(tree.Name, written.receives.len);
    const arguments = try checker.arena.alloc(tree.Argument, written.receives.len);
    for (written.receives, receives, arguments, 0..) |field, *name, *argument, i| {
        // Nobody can write such a name.
        name.* = .{ .text = try std.fmt.allocPrint(checker.arena, "{d}", .{i}), .span = span };
        argument.* = .{ .name = field.name, .value = try made(body, span, .{ .name = .{ .text = name.text, .types = &.{} } }) };
    }

    const of = try made(body, span, .{ .name = .{ .text = function.name, .types = &.{} } });
    const call = try made(body, span, .{ .call = .{ .of = of, .values = arguments, .contents = null } });
    const value = if (function.gives.is == .fails) try made(body, span, .{ .@"try" = call }) else call;

    const type_ = (try functions.typeOf(checker, function)).is.function;
    return values.innerFunction(body, .{ .receives = receives, .types = type_.receives, .inside = .{ .value = value }, .gives = type_.gives, .span = span });
}

fn made(body: *Body, span: Span, is: tree.Expr.Is) Error!*const tree.Expr {
    return body.checker.new(tree.Expr{ .span = span, .is = is });
}
