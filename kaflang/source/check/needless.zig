//! Imports that nothing needs. They are no mistake, only worth telling.
const std = @import("std");
const tree = @import("../tree.zig");
const Checker = @import("checker.zig").Checker;
const Mistake = @import("../source.zig").Mistake;
const Mistakes = @import("../source.zig").Mistakes;
const Module = @import("modules.zig").Module;

pub fn find(checker: *const Checker, modules: []const *Module) error{OutOfMemory}![]const Mistake {
    var found: Mistakes = .{ .arena = checker.arena };
    for (modules) |module| for (module.files) |file| {
        const is_seen = !hasOpenTypes(file.tree);
        for (file.tree.imports, file.imported.items) |import, imported| {
            const is_needed = checker.needed.contains(.{ .file = file, .module = imported }) or try takesPart(checker.arena, imported);
            if (is_needed or (!is_seen and mentions(file, import, imported))) continue;
            try found.add(file.source, import.module.span, "nothing here needs {s}", .{import.module.text});
        }
    };
    return found.list.items;
}

/// Its things, or those of what it imports, are there without anybody saying their names.
fn takesPart(arena: std.mem.Allocator, imported: *const Module) error{OutOfMemory}!bool {
    var reached: std.ArrayList(*const Module) = .empty;
    try reached.append(arena, imported);
    var next: usize = 0;
    while (next < reached.items.len) : (next += 1) {
        for (reached.items[next].files) |file| {
            for (file.tree.items) |item| if (item.is == .thing) return true;
            for (file.imported.items) |module| {
                if (std.mem.indexOfScalar(*const Module, reached.items, module) == null) try reached.append(arena, module);
            }
        }
    }
    return false;
}

/// What has a `<T>` is only looked at once somebody says what that is, which may never happen here.
fn hasOpenTypes(file: tree.File) bool {
    for (file.items) |item| {
        const generics, const members: []const tree.Member = switch (item.is) {
            .function => |function| .{ function.generics, &.{} },
            inline .structure, .enumeration, .interface => |declared| .{ declared.generics, declared.members },
            else => continue,
        };
        if (generics.len > 0) return true;
        for (members) |member| if (member == .function and member.function.generics.len > 0) return true;
    }
    return false;
}

/// Whether a word of it stands anywhere. That may be by chance, but it never says too much.
fn mentions(file: *const Module.File, import: tree.Import, imported: *const Module) bool {
    const short = if (import.short) |name| name.text else imported.shortName();
    var lines = std.mem.splitScalar(u8, file.source.text, '\n');
    while (lines.next()) |line| {
        const start = std.mem.trimStart(u8, line, " ");
        if (std.mem.startsWith(u8, start, "import ") or std.mem.startsWith(u8, start, "//")) continue;

        var words = std.mem.tokenizeAny(u8, line, " .,:;(){}[]<>=!?&|+-*/%~^\"'\\0123456789");
        while (words.next()) |word| {
            if (std.mem.eql(u8, word, short) or (import.all and imported.names.contains(word))) return true;
        }
    }
    return false;
}
