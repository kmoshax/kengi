//! What does something has brackets, and what is something has none. So a name with brackets behind it never means a
//! number or a text of that name, and `max(a, b)` finds the function also where something is called `max`.
const functions = @import("functions.zig");
const members = @import("members.zig");
const Checker = @import("checker.zig").Checker;
const Error = @import("checker.zig").Error;
const Type = @import("types.zig").Type;

/// Also what may be missing: whoever calls that is told so, instead of reaching another one of the same name.
pub fn isFunction(type_: *const Type) bool {
    return type_.present().is == .function;
}

/// `found` is a member of `owner`.
pub fn isMember(checker: *Checker, owner: *const Type, found: members.Found) Error!bool {
    return switch (found) {
        .part, .state => false,
        // Whoever calls these is told what to do instead.
        .handler, .remove, .clash => true,

        .promise => |index| !owner.is.interface.promises[index].is_value or isFunction(owner.is.interface.promises[index].gives),
        .offer => |index| {
            const kind = if (owner.is == .kind) owner.is.kind else owner.is.thing.kind;
            const promise = kind.offers[index].promise;
            return !promise.is_value or isFunction(promise.gives);
        },
        .member => |member| {
            if (member.declared == .function) return true;
            return isFunction((try functions.functionOf(checker, member.declared, member.scope, owner)).gives);
        },
        .through => |way| isMember(checker, held(owner, way.step.*), way.then.*),
        else => isFunction(held(owner, found)),
    };
}

/// The type of something that has a place of its own.
fn held(owner: *const Type, found: members.Found) *const Type {
    return switch (found) {
        .field => |index| owner.is.structure.fields[index].type,
        .thing_field => |index| owner.is.thing.fields.fields[index].type,
        .state_field => |place| owner.is.thing.states().?.cases[place.state].inside.?.fields[place.index].type,
        .setting => |index| owner.is.thing.settings[index].type,
        .case_field => |index| owner.is.enumeration.has[index].type,
        else => unreachable,
    };
}
