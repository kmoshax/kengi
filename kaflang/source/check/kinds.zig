//! What a library says about the things that are made with its word.
const std = @import("std");
const tree = @import("../tree.zig");
const close = @import("close.zig");
const declarations = @import("declarations.zig");
const names = @import("names.zig");
const program = @import("program.zig");
const Checker = @import("checker.zig").Checker;
const Error = @import("checker.zig").Error;
const Kind = program.Kind;
const Module = @import("modules.zig").Module;
const Modules = @import("modules.zig").Modules;
const Scope = program.Scope;
const Type = @import("types.zig").Type;

pub fn typeOf(checker: *Checker, declared: Module.Declared) Error!*const Type {
    const key = try checker.keyOf(declared.item, null, &.{});
    if (checker.types_made.get(key)) |known| return known;

    const written = &declared.item.is.kind;
    const kind = try checker.new(Kind{
        .name = try Modules.nameOfKind(checker.arena, written.name.text),
        .id = checker.newId(),
        .declared = written,
        .scope = .{ .module = declared.module, .file = declared.file },
    });
    kind.type = try checker.types.of(.{ .kind = kind });
    try checker.program.kinds.append(checker.arena, kind);
    try checker.types_made.put(checker.arena, key, kind.type);
    return kind.type;
}

/// The kind that a word in front of a name stands for.
pub fn called(checker: *Checker, scope: Scope, word: tree.Name) Error!*Kind {
    const declared = try find(checker, scope, word) orelse
        return checker.fail(scope, word.span, "there is no kind called {s} here{f}", .{ word.text, close.toKind(scope, word.text) });
    const kind = (try typeOf(checker, declared)).is.kind;
    try ready(checker, kind);
    return kind;
}

/// Its library only has to be imported, because a word like this never stands for anything else.
fn find(checker: *Checker, scope: Scope, word: tree.Name) Error!?Module.Declared {
    if (scope.module.words.get(word.text)) |own| return own;

    var found: ?Module.Declared = null;
    for (scope.file.imported.items) |module| {
        const declared = module.words.get(word.text) orelse continue;
        if (!declared.item.public) continue;
        if (found) |other| {
            return checker.fail(scope, word.span, "both {s} and {s} have a kind called {s}", .{ other.module.name, module.name, word.text });
        }
        found = declared;
    }
    return found;
}

pub fn ready(checker: *Checker, kind: *Kind) Error!void {
    if (!try declarations.begin(&kind.progress)) return;
    errdefer kind.progress = .broken;

    kind.settings = try declarations.fieldsOf(checker, kind.scope, kind.declared.receives);
    const handlers = kind.declared.handlers;
    const promises = try checker.arena.alloc(Kind.Promise, handlers.len);
    for (handlers, promises, 0..) |handler, *promise, i| {
        for (handlers[0..i]) |earlier| {
            const is_known = std.mem.eql(u8, earlier.name.text, handler.name.text);
            if (is_known) return checker.fail(kind.scope, handler.name.span, "there is already an on {s}", .{handler.name.text});
        }
        promise.* = try promised(checker, kind.scope, handler);
    }
    kind.promises = promises;
    kind.progress = .ready;
}

fn promised(checker: *Checker, scope: Scope, handler: tree.Handler) Error!Kind.Promise {
    return .{
        .name = handler.name.text,
        .receives = try received(checker, scope, handler),
        .gives = if (handler.gives) |written| try names.typeOf(checker, scope, written) else try checker.types.of(.nothing),
    };
}

/// What a handler receives that says it all by itself.
pub fn received(checker: *Checker, scope: Scope, handler: tree.Handler) Error![]const program.Field {
    const fields = try checker.arena.alloc(program.Field, handler.receives.len);
    for (handler.receives, fields) |written, *field| {
        const name = written.name;
        const type_ = try names.typeOf(checker, scope, written.type orelse
            return checker.fail(scope, name.span, "say the type of what is received here", .{}));
        field.* = .{ .name = name.text, .type = type_, .public = true, .using = try declarations.isUsed(checker, scope, &written, type_) };
    }
    return fields;
}
