//! What functions receive and give, and the way into their bodies.
const std = @import("std");
const tree = @import("../tree.zig");
const constants = @import("constants.zig");
const declarations = @import("declarations.zig");
const handlers = @import("handlers.zig");
const names = @import("names.zig");
const nested = @import("nested.zig");
const program = @import("program.zig");
const statements = @import("statements.zig");
const values = @import("values.zig");
const Block = @import("code.zig").Block;
const Body = @import("body.zig").Body;
const Checker = @import("checker.zig").Checker;
const Error = @import("checker.zig").Error;
const Function = program.Function;
const Local = program.Local;
const Scope = program.Scope;
const Span = @import("../source.zig").Span;
const Through = @import("failing.zig").Through;
const Type = @import("types.zig").Type;

/// `scope` already holds everything the function is given, also by the type it belongs to.
pub fn functionOf(checker: *Checker, declared: Function.Declared, scope: Scope, owner: ?*const Type) Error!*Function {
    return make(checker, declared, scope, owner, null);
}

/// The same function once more, for when what is lent to it fails.
pub fn withThrough(checker: *Checker, usual: *const Function, through: Through) Error!*Function {
    if (usual.around != null) return checker.fail(usual.scope, nameOf(usual).span, "what is lent to a function inside of another one cannot fail yet, so write this one outside", .{});
    return make(checker, usual.declared, usual.scope, usual.owner, through);
}

fn make(checker: *Checker, declared: Function.Declared, scope: Scope, owner: ?*const Type, through: ?Through) Error!*Function {
    const place: *const anyopaque, const name = switch (declared) {
        inline else => |declaration| .{ declaration, declaration.name },
    };
    const key = try checker.keyOf(place, owner, scope.given, if (through) |known| known.receives else &.{});
    const entry = try checker.functions_made.getOrPut(checker.arena, key);
    if (entry.found_existing) {
        const known = entry.value_ptr.*;
        return switch (known.progress) {
            .ready => known,
            .started => checker.fail(scope, name.span, "say what {s} gives, because it needs itself", .{name.text}),
            .untouched, .broken => error.Mistake,
        };
    }

    const function = try checker.new(Function{
        .name = name.text,
        .id = checker.newId(),
        .declared = declared,
        .scope = scope,
        .progress = .started,
        .owner = owner,
        .through = through,
    });
    entry.value_ptr.* = function;
    errdefer function.progress = .broken;

    if (owner) |type_| function.self = try checker.new(Local{ .name = "self", .id = checker.newId(), .type = type_, .span = name.span, .lent = true });
    switch (declared) {
        .function => |written| try readSignature(checker, function, written),
        .handler => |written| try handlers.readSignature(checker, function, written),
        .value => |field| {
            function.native = field.native;
            try readGives(checker, function, field.type, if (field.worked_out) |value| .{ .value = value } else null);
        },
    }
    try finish(checker, function);

    const is_main = owner == null and std.mem.eql(u8, name.text, "main") and scope.module.isMain();
    if (is_main) try takeMain(checker, function, name.span);
    return function;
}

/// Everything is known that others need to call it.
pub fn finish(checker: *Checker, function: *Function) Error!void {
    function.progress = .ready;
    try checker.program.functions.append(checker.arena, function);
    if (function.body == null and !function.native) try checker.waiting.append(checker.arena, function);
}

/// What it is when it is used as a value.
pub fn typeOf(checker: *Checker, function: *const Function) Error!*const Type {
    const received = receivedInBrackets(function);
    const receives = try checker.arena.alloc(*const Type, received.len);
    for (received, receives) |each, *to| to.* = each.local.type;
    return checker.types.of(.{ .function = .{ .receives = receives, .gives = function.gives } });
}

/// What stands in its brackets, without what it takes from the function around it.
fn receivedInBrackets(function: *const Function) []const Function.Received {
    const from_around = if (function.around) |around| around.receives.len else 0;
    return function.receives[0 .. function.receives.len - from_around];
}

/// The program begins here.
pub fn takeMain(checker: *Checker, main: *Function, span: Span) Error!void {
    const arguments = try checker.types.list(try checker.types.of(.text));
    const receives_right = switch (main.receives.len) {
        0 => true,
        1 => main.receives[0].local.type == arguments and !main.receives[0].local.lent,
        else => false,
    };
    const gives_right = switch (main.gives.is) {
        .nothing => true,
        .fails => |fails| fails.value.is == .nothing and fails.mistake == null,
        else => false,
    };
    if (!receives_right) return checker.fail(main.scope, span, "main receives nothing or args: [string]", .{});
    if (!gives_right) return checker.fail(main.scope, span, "main gives nothing, or void!", .{});
    checker.program.main = main;
}

pub fn readSignature(checker: *Checker, function: *Function, written: *const tree.Function) Error!void {
    const scope = function.scope;
    function.native = written.native;
    function.changes_self = written.changes_self;
    function.waits = written.waits;

    const receives = try checker.arena.alloc(Function.Received, written.receives.len);
    for (written.receives, receives, 0..) |field, *to, i| {
        const usual = if (field.type) |shown| try names.typeOf(checker, scope, shown) else blk: {
            const value = field.value orelse return checker.fail(scope, field.name.span, "{s} needs a type here", .{field.name.text});
            break :blk (try constants.inScope(checker, scope, value, null)).type;
        };
        const type_ = if (function.through == null or function.around != null) usual else function.through.?.receives[i];
        const is_lent = field.type != null and field.type.?.lent;
        // What `T` stands for may be a function too, but that is lent like anything else.
        const is_only_called = is_lent and field.type.?.is == .function and type_.is == .function;
        const local = try checker.new(Local{
            .name = field.name.text,
            .id = checker.newId(),
            .type = type_,
            .span = field.name.span,
            .lent = is_lent and !is_only_called,
            .is_only_called = is_only_called,
            .hands_on = type_ != usual,
            .using = try declarations.isUsed(checker, scope, &field, type_),
        });
        to.* = .{ .local = local, .default = field.value, .unnamed = field.unnamed };
    }
    const from_around = if (function.around) |around| around.receives else &.{};
    function.receives = try std.mem.concat(checker.arena, Function.Received, &.{ receives, from_around });
    try readGives(checker, function, written.gives, written.body);
}

/// `=> value` shows what it gives. A block without a type gives nothing.
fn readGives(checker: *Checker, function: *Function, written: ?*const tree.Type, body: ?tree.Body) Error!void {
    const shows_type = written == null and body != null and body.? == .value;
    if (!shows_type) {
        const usual = if (written) |type_| try names.typeOfResult(checker, function.scope, type_) else try checker.types.of(.nothing);
        function.gives = if (function.through) |*through| try through.gives(&checker.types, usual) else usual;
        return;
    }

    var inside = try enter(checker, function);
    const value = try values.settled(&inside, body.?.value, null);
    function.gives = if (function.through) |*through| try through.gives(&checker.types, value.type) else value.type;
    function.body = .{ .statements = &.{}, .value = value };
}

pub fn enter(checker: *Checker, function: *Function) Error!Body {
    var body: Body = .{ .checker = checker, .scope = function.scope, .function = function };
    if (function.around) |around| try nested.enter(&body, around);
    for (receivedInBrackets(function)) |received| {
        const has_name = received.local.name.len > 0;
        if (has_name) try body.addLocal(received.local);
        if (received.local.using) try body.used.append(checker.arena, received.local);
    }
    return body;
}

pub fn checkBody(checker: *Checker, function: *Function) Error!void {
    var body = try enter(checker, function);
    body.gives = function.gives;

    const written: tree.Body = switch (function.declared) {
        .function => |declared| declared.body.?,
        .handler => |handler| handler.body.?,
        .value => |field| .{ .value = field.worked_out.? },
    };
    switch (written) {
        .block => |list| {
            const block = try statements.block(&body, list);
            if (!block.leaves) switch (body.valueWanted().?.is) {
                .nothing => {},
                .never => return checker.fail(function.scope, nameOf(function).span, "{s} can come to its end, and never says that it does not", .{function.name}),
                else => return checker.fail(function.scope, nameOf(function).span, "{s} can end without a value", .{function.name}),
            };
            function.body = block;
        },
        .value => |value| function.body = try valueBody(&body, value),
    }
}

fn nameOf(function: *const Function) tree.Name {
    return switch (function.declared) {
        inline else => |declared| declared.name,
    };
}

/// The value of `=> value`. When nothing is wanted it is only done.
pub fn valueBody(body: *Body, value: *const tree.Expr) Error!Block {
    const wanted = body.valueWanted();
    if (wanted != null and wanted.?.is == .nothing) {
        const done = try values.done(body, value);
        const list = try body.checker.arena.dupe(@import("code.zig").Statement, &.{.{ .do = done }});
        return .{ .statements = list, .leaves = done.type.is == .never };
    }
    const found = if (wanted) |type_| try values.settled(body, value, type_) else try values.gladly(body, value, body.helps);
    return .{ .statements = &.{}, .value = found, .leaves = found.type.is == .never };
}
