//! A program that is understood: every name points at what it means, and every value has a type.
//! Nothing here knows what it will be turned into.
const std = @import("std");
const tree = @import("../tree.zig");
const code = @import("code.zig");
const Module = @import("modules.zig").Module;
const Span = @import("../source.zig").Span;
const Type = @import("types.zig").Type;

/// Only what is used is here, in the order in which it was met.
pub const Program = struct {
    structs: std.ArrayList(*Struct) = .empty,
    enums: std.ArrayList(*Enum) = .empty,
    interfaces: std.ArrayList(*Interface) = .empty,
    constants: std.ArrayList(*Constant) = .empty,
    functions: std.ArrayList(*Function) = .empty,
    main: ?*Function = null,
    /// What a mistake becomes that is made outside of kaflang.
    failure: ?*const Type = null,
};

/// What a name like `T` or `N` stands for.
pub const Given = struct {
    name: []const u8,
    is: union(enum) { type: *const Type, number: i128 },
};

/// Where the names in a declaration are looked up.
pub const Scope = struct {
    module: *Module,
    file: *const Module.File,
    given: []const Given = &.{},
};

/// Declarations are looked into only when somebody needs them, and may need each other.
pub const Progress = enum { untouched, started, ready, broken };

pub const Struct = struct {
    name: []const u8,
    id: usize,
    declared: *const tree.Struct,
    scope: Scope,
    type: *const Type = undefined,
    progress: Progress = .untouched,
    fields: []const Field = &.{},
    follows: []const *Interface = &.{},

    pub fn fieldIndex(self: *const Struct, name: []const u8) ?usize {
        return indexOf(self.fields, name);
    }
};

pub const Field = struct {
    name: []const u8,
    type: *const Type,
    default: ?*const code.Expr = null,
    public: bool = false,
    /// `pub var`: others may change it too.
    open: bool = false,
};

pub const Enum = struct {
    name: []const u8,
    id: usize,
    declared: *const tree.Enum,
    scope: Scope,
    type: *const Type = undefined,
    progress: Progress = .untouched,
    /// What every case has.
    has: []const Field = &.{},
    cases: []const Case = &.{},
    follows: []const *Interface = &.{},

    pub const Case = struct {
        name: []const u8,
        carries: []const Field = &.{},
        /// One for each of `has`.
        values: []const *const code.Expr = &.{},
    };

    pub fn caseIndex(self: *const Enum, name: []const u8) ?usize {
        return indexOf(self.cases, name);
    }
};

fn indexOf(list: anytype, name: []const u8) ?usize {
    for (list, 0..) |item, i| if (std.mem.eql(u8, item.name, name)) return i;
    return null;
}

pub const Interface = struct {
    name: []const u8,
    id: usize,
    declared: *const tree.Interface,
    scope: Scope,
    type: *const Type = undefined,
    progress: Progress = .untouched,
    promises: []const Promise = &.{},
    /// The types that were turned into it.
    answers: std.ArrayList(Answer) = .empty,

    pub const Promise = struct {
        name: []const u8,
        /// Without brackets.
        is_value: bool,
        receives: []const *const Type,
        gives: *const Type,
        /// What a type gets that says nothing about it.
        usual: ?tree.Body,
        declared: *const tree.Member,
    };

    /// One part for each promise.
    pub const Answer = struct { type: *const Type, parts: []const Part };
    pub const Part = union(enum) { function: *Function, field: usize };
};

pub const Constant = struct {
    name: []const u8,
    id: usize,
    declared: *const tree.Field,
    scope: Scope,
    progress: Progress = .untouched,
    value: *const code.Expr = undefined,
};

pub const Function = struct {
    name: []const u8,
    id: usize,
    declared: Declared,
    scope: Scope,
    progress: Progress = .untouched,
    /// The type it belongs to.
    owner: ?*const Type = null,
    self: ?*Local = null,
    receives: []const Received = &.{},
    gives: *const Type = undefined,
    /// Missing while it is being checked, and when it is written in Zig.
    body: ?code.Block = null,
    native: bool = false,
    /// It changes the value that it is called on.
    changes_self: bool = false,

    pub const Declared = union(enum) {
        function: *const tree.Function,
        /// `area => pi * radius * radius` has no brackets.
        value: *const tree.Field,
    };

    pub const Received = struct {
        local: *Local,
        default: ?*const tree.Expr = null,
        /// It never has to be named.
        unnamed: bool = false,
    };
};

/// Something that has a name inside a function.
pub const Local = struct {
    name: []const u8,
    id: usize,
    type: *const Type,
    span: Span,
    /// Made with `let` or `var`, and nobody else holds what is in it.
    owned: bool = false,
    /// Made with `var`.
    can_change: bool = false,
    /// It stands for a part of something that changes while it is used, so it has to be a copy.
    disturbed: bool = false,
    /// It belongs to somebody else: `self`, `&buffer`, and `ball` in `for &ball in balls`.
    lent: bool = false,
    /// It is only another name for a part of this.
    part_of: ?*const code.Expr = null,
};
