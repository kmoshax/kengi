//! Turns the trees of all files into a program, or says what is wrong with them.
const std = @import("std");
const tree = @import("../tree.zig");
const declarations = @import("declarations.zig");
const functions = @import("functions.zig");
const changes = @import("changes.zig");
const together = @import("together.zig");
const waits = @import("waits.zig");
const hiding = @import("hiding.zig");
const interfaces = @import("interfaces.zig");
const names = @import("names.zig");
const needless = @import("needless.zig");
const program = @import("program.zig");
const states = @import("states.zig");
const things = @import("things.zig");
const Mistakes = @import("../source.zig").Mistakes;
const Module = @import("modules.zig").Module;
const Span = @import("../source.zig").Span;
const Type = @import("types.zig").Type;
const Types = @import("types.zig").Types;
const Unit = @import("unit.zig").Unit;

pub const Error = Mistakes.Error;

pub const Checker = struct {
    arena: std.mem.Allocator,
    mistakes: *Mistakes,
    core: *Module,
    types: Types,
    program: program.Program = .{},

    /// One for each declaration, and for each set of types that a generic one was given.
    types_made: std.StringHashMapUnmanaged(*const Type) = .empty,
    functions_made: std.StringHashMapUnmanaged(*program.Function) = .empty,
    constants_made: std.AutoHashMapUnmanaged(*const tree.Item, *program.Constant) = .empty,
    bases: std.AutoHashMapUnmanaged([*]const u8, *Unit.Base) = .empty,
    /// Units that are being worked out from others.
    measuring: std.ArrayList(*const tree.Item) = .empty,

    /// Their bodies are still to be checked.
    waiting: std.ArrayList(*program.Function) = .empty,
    unchecked_things: std.ArrayList(*program.Thing) = .empty,
    changes: std.ArrayList(changes.Needed) = .empty,
    watched: std.ArrayList(changes.Watched) = .empty,
    contents: std.ArrayList(changes.Contents) = .empty,
    /// The modules that something in a file came from.
    needed: std.AutoHashMapUnmanaged(Imported, void) = .empty,
    used_names: std.AutoHashMapUnmanaged(hiding.Use, void) = .empty,
    hidings: std.ArrayList(hiding.Hiding) = .empty,
    /// Every `wait`.
    waits: std.ArrayList(waits.Mark) = .empty,
    /// Every `wait (a, b)`.
    together: std.ArrayList(together.Group) = .empty,

    pub const Imported = struct { file: *const Module.File, module: *const Module };

    pub fn need(self: *Checker, file: *const Module.File, module: *const Module) error{OutOfMemory}!void {
        try self.needed.put(self.arena, .{ .file = file, .module = module }, {});
    }

    pub fn init(arena: std.mem.Allocator, mistakes: *Mistakes, core: *Module) Checker {
        return .{ .arena = arena, .mistakes = mistakes, .core = core, .types = .{ .arena = arena } };
    }

    /// Everything in the module and in the folders that it needs, and whatever that uses.
    pub fn check(self: *Checker, module: *Module) error{OutOfMemory}!void {
        try goOn(self.needFailure());
        const modules = try self.withFolders(module);
        for (modules) |each| for (each.files) |file| {
            for (file.tree.items) |*item| {
                try goOn(declarations.checkItem(self, .{ .item = item, .file = file, .module = each }));
                try self.checkWaiting();
            }
        };
        if (self.program.main == null) {
            try goOn(self.findMain(modules));
            try self.checkWaiting();
        }
        try self.checkMentioned();
        try goOn(hiding.checkAll(self));
        try changes.checkAll(self);
        try states.checkAll(self);
        if (self.mistakes.list.items.len == 0) self.program.notes = try needless.find(self, modules);
    }

    /// The module, and all folders of the same program that it needs.
    fn withFolders(self: *Checker, module: *Module) error{OutOfMemory}![]const *Module {
        var all: std.ArrayList(*Module) = .empty;
        try all.append(self.arena, module);
        var index: usize = 0;
        while (index < all.items.len) : (index += 1) {
            for (all.items[index].files) |file| for (file.imported.items) |imported| {
                const is_new = imported.root == module.root and std.mem.indexOfScalar(*Module, all.items, imported) == null;
                if (is_new) try all.append(self.arena, imported);
            };
        }
        return all.items;
    }

    /// The Zig of a library may say any of its types, whichever of them the program uses.
    fn nameTypes(self: *Checker, library: *Module) error{OutOfMemory}!void {
        for (library.files) |file| for (file.tree.items) |*item| switch (item.is) {
            inline .structure, .enumeration => |declared| {
                if (declared.generics.len > 0) continue;
                const scope: program.Scope = .{ .module = library, .file = file };
                try goOn(declarations.nameType(self, scope, item));
            },
            else => {},
        };
    }

    /// Types that are only named somewhere still have to be complete, because native code may look inside.
    fn checkMentioned(self: *Checker) error{OutOfMemory}!void {
        for (self.program.functions.items) |function| if (function.native) try self.nameTypes(function.scope.module);
        // More may be found on the way.
        var structs: usize = 0;
        var enums: usize = 0;
        while (true) {
            if (structs < self.program.structs.items.len) {
                try goOn(declarations.readyStruct(self, self.program.structs.items[structs]));
                structs += 1;
            } else if (enums < self.program.enums.items.len) {
                try goOn(declarations.readyEnum(self, self.program.enums.items[enums]));
                enums += 1;
            } else return;
            try self.checkWaiting();
        }
    }

    /// A library may know how such programs begin.
    fn findMain(self: *Checker, modules: []const *Module) Error!void {
        var found: ?*Module = null;
        for (modules) |module| for (module.files) |file| for (file.tree.imports, file.imported.items) |import, imported| {
            const declared = names.publicName(imported, "main") orelse continue;
            const is_known = imported == found or imported.root == module.root;
            if (is_known or declared.item.is != .function) continue;

            const scope: program.Scope = .{ .module = imported, .file = declared.file };
            if (found) |other| {
                const here: program.Scope = .{ .module = module, .file = file };
                return self.fail(here, import.module.span, "both {s} and {s} know how to begin, so this needs its own fn main( )", .{ other.name, imported.name });
            }
            found = imported;
            try self.need(file, imported);
            const main = try functions.functionOf(self, .{ .function = &declared.item.is.function }, scope, null);
            try functions.takeMain(self, main, declared.item.name().span);
        };
    }

    /// What goes wrong in native code is only said in words, and those become a `Failure`.
    fn needFailure(self: *Checker) Error!void {
        const declared = self.core.names.get("Failure").?;
        const scope: program.Scope = .{ .module = self.core, .file = declared.file };
        const span = declared.item.name().span;
        const failure = (try declarations.typeOfItem(self, scope, declared, &.{}, span)).?;
        const any = try interfaces.anyMistake(self, scope, span);
        _ = try interfaces.answer(self, any.is.interface, failure, scope, span);
        self.program.failure = failure;
    }

    fn checkWaiting(self: *Checker) error{OutOfMemory}!void {
        while (true) {
            if (self.waiting.pop()) |function| {
                try goOn(functions.checkBody(self, function));
            } else if (self.unchecked_things.pop()) |thing| {
                try goOn(things.check(self, thing));
            } else return;
        }
    }

    /// A mistake is already in the list, and does not hide those in other declarations.
    fn goOn(result: Error!void) error{OutOfMemory}!void {
        result catch |failure| switch (failure) {
            error.Mistake => {},
            error.OutOfMemory => return error.OutOfMemory,
        };
    }

    pub fn newId(self: *Checker) usize {
        self.program.id_count += 1;
        return self.program.id_count;
    }

    pub fn new(self: *Checker, value: anytype) error{OutOfMemory}!*@TypeOf(value) {
        const place = try self.arena.create(@TypeOf(value));
        place.* = value;
        return place;
    }

    pub fn fail(self: *Checker, scope: program.Scope, span: Span, comptime what: []const u8, args: anytype) Error {
        return self.mistakes.fail(scope.file.source, span, what, args);
    }

    /// Both are in the same file.
    pub fn failTaken(self: *Checker, scope: program.Scope, name: []const u8, span: Span, other: Span) Error {
        const line, _ = scope.file.source.lineAndColumn(other.from);
        return self.fail(scope, span, "there is already a {s}, in line {d}", .{ name, line });
    }

    /// The same for the same declaration and types.
    pub fn keyOf(self: *Checker, declared: *const anyopaque, owner: ?*const Type, given: []const program.Given, types: []const *const Type) error{OutOfMemory}![]const u8 {
        var key: std.Io.Writer.Allocating = .init(self.arena);
        const out = &key.writer;
        out.print("{x} {x}", .{ @intFromPtr(declared), if (owner) |type_| @intFromPtr(type_) else 0 }) catch return error.OutOfMemory;
        for (given) |each| switch (each.is) {
            .type => |type_| out.print(" {x}", .{@intFromPtr(type_)}) catch return error.OutOfMemory,
            .number => |number| out.print(" #{d}", .{number}) catch return error.OutOfMemory,
        };
        for (types) |type_| out.print(" !{x}", .{@intFromPtr(type_)}) catch return error.OutOfMemory;
        return key.written();
    }
};
