//! A program that is understood: every name points at what it means, and every value has a type.
//! Nothing here knows what it will be turned into.
const std = @import("std");
const tree = @import("../tree.zig");
const code = @import("code.zig");
const Mistake = @import("../source.zig").Mistake;
const Module = @import("modules.zig").Module;
const Through = @import("failing.zig").Through;
const Span = @import("../source.zig").Span;
const Type = @import("types.zig").Type;

/// Only what is used is here, in the order in which it was met.
pub const Program = struct {
    structs: std.ArrayList(*Struct) = .empty,
    enums: std.ArrayList(*Enum) = .empty,
    interfaces: std.ArrayList(*Interface) = .empty,
    kinds: std.ArrayList(*Kind) = .empty,
    things: std.ArrayList(*Thing) = .empty,
    constants: std.ArrayList(*Constant) = .empty,
    functions: std.ArrayList(*Function) = .empty,
    main: ?*Function = null,
    /// What a mistake becomes that is made outside of kaflang.
    failure: ?*const Type = null,
    /// What is right, and could still be better.
    notes: []const Mistake = &.{},
    /// No number above this one was given to anything.
    id_count: usize = 0,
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
    /// Inside of this state of a thing.
    state: ?usize = null,

    /// Something was called with a `T` that is `void`. Whoever called it hears about what cannot be, and not the one who wrote it.
    pub fn isForNothing(self: Scope) bool {
        return for (self.given) |given| {
            if (given.is == .type and given.is.type.is == .nothing) break true;
        } else false;
    }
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
    /// Somebody may make one from what is written elsewhere, and needs to know what its fields are usually.
    is_data: bool = false,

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
    /// What is in it can be used as if it were here.
    using: bool = false,
    /// It never has to be named.
    unnamed: bool = false,
    /// Its type leads back to the one that has it, so it lies elsewhere.
    deep: bool = false,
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
    /// The same as for a struct.
    is_data: bool = false,

    pub const Case = struct {
        name: []const u8,
        carries: []const Field = &.{},
        /// One for each of `has`.
        values: []const *const code.Expr = &.{},
        /// For a state of a thing: what it carries and has, in a struct of its own.
        inside: ?*Struct = null,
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
    pub const Part = union(enum) { function: *Function, field: usize, case_field: usize };
};

/// A word that a library adds, and everything that was made with it.
pub const Kind = struct {
    name: []const u8,
    id: usize,
    declared: *const tree.Kind,
    scope: Scope,
    type: *const Type = undefined,
    progress: Progress = .untouched,
    /// What stands in brackets behind the name of a thing.
    settings: []const Field = &.{},
    promises: []const Promise = &.{},
    /// What every thing of this kind has.
    offers: []const Offer = &.{},
    things: std.ArrayList(*Thing) = .empty,

    /// A handler that the library calls.
    pub const Promise = struct {
        name: []const u8,
        receives: []const Field,
        gives: *const Type,
    };

    pub const Offer = struct {
        name: []const u8,
        promise: Interface.Promise,
        /// For things that say nothing about it themselves, and for every thing when it is native.
        usual: ?*Function = null,

        pub fn isNative(self: Offer) bool {
            return self.usual != null and self.usual.?.native;
        }
    };

    pub fn promiseIndex(self: *const Kind, name: []const u8) ?usize {
        return indexOf(self.promises, name);
    }

    pub fn offerIndex(self: *const Kind, name: []const u8) ?usize {
        return indexOf(self.offers, name);
    }
};

/// There is only one of each that is made. A value of this type says which one.
/// What is known of a thing while its own fields are being looked at.
var nothing_yet: Struct = .{ .name = "", .id = 0, .declared = undefined, .scope = undefined };

pub const Thing = struct {
    name: []const u8,
    id: usize,
    declared: *const tree.Thing,
    scope: Scope,
    type: *const Type = undefined,
    progress: Progress = .untouched,
    kind: *Kind,
    /// One for each of the kind.
    settings: []const *const code.Expr = &.{},
    /// What it holds, in all states.
    fields: *Struct = &nothing_yet,
    /// The place of `state` among the fields.
    state_field: ?usize = null,
    handlers: []const *Handler = &.{},
    handlers_progress: Progress = .untouched,
    /// How it answers what its kind offers. Missing where it says nothing about it.
    answers: []const ?*Function = &.{},

    pub fn states(self: *const Thing) ?*Enum {
        return self.fields.fields[self.state_field orelse return null].type.is.enumeration;
    }

    pub fn handler(self: *const Thing, name: []const u8) ?*Handler {
        for (self.handlers) |each| if (std.mem.eql(u8, each.name, name)) return each;
        return null;
    }
};

/// What a thing does when something of this name reaches it.
pub const Handler = struct {
    name: []const u8,
    id: usize,
    receives: []const Field,
    gives: *const Type,
    /// The first that fits is the one that runs.
    answers: std.ArrayList(Answer) = .empty,

    pub const Answer = struct {
        function: *Function,
        /// Only in this state.
        state: ?usize,
        /// Only when it receives these. One for each that it receives.
        wanted: []const ?*const code.Expr,
    };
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
    /// It changes the state of the thing that it is called on.
    changes_state: bool = false,
    /// Others may be at work before it ends.
    waits: bool = false,
    /// It calls something that has a mistake in it, so nobody knows whether that waits.
    is_unsure: bool = false,
    /// The same, unless a handler has called it. What a handler sends arrives when that has ended.
    sends: bool = false,
    /// It runs what is lent to it several times at the same time.
    runs_at_once: bool = false,
    /// Filled when it is written inside another one.
    around: ?Around = null,
    /// Filled when what is lent to it fails.
    through: ?Through = null,

    pub const Around = struct {
        /// What it uses from there, first what is there with `using`. It stands behind everything else that it receives.
        receives: []const Received,
        /// Others from there that it can call, and itself.
        functions: []const *Local,
        /// Everything that has a name there, so that nothing in here hides it.
        names: []const *const Local,
    };

    pub const Declared = union(enum) {
        function: *const tree.Function,
        handler: *const tree.Handler,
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
    /// What is in it can be used without its name.
    using: bool = false,
    /// A function that may use what is around it, because it is gone before that is: `contents: &fn()`.
    is_only_called: bool = false,
    /// The same, and it fails, which nobody knows who calls it here.
    hands_on: bool = false,
    /// It belongs to the function around the one that receives it.
    outside: bool = false,
    /// It is the name of a function that is written here.
    function: ?*Function = null,
    /// It is only another name for a part of this.
    part_of: ?*const code.Expr = null,

    /// What stands before `?.`, once it is there.
    pub fn isUnnamed(self: *const Local) bool {
        return self.name.len == 0;
    }
};
