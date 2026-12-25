//! Everything is a value in kaflang, and lists share their memory in Zig. This says where a copy is needed so
//! that nobody notices.
const changes = @import("../check/changes.zig");
const code = @import("../check/code.zig");
const inside = @import("../check/inside.zig");
const program = @import("../check/program.zig");
const Expr = code.Expr;
const Local = program.Local;
const Type = @import("../check/types.zig").Type;

/// When this value is kept somewhere, it still belongs to somebody else too.
pub fn needsCopy(value: *const Expr) bool {
    return value.type.holdsMemory() and isPlace(value);
}

/// A variable that ends here gives away what is in it.
pub fn needsCopyToLeave(value: *const Expr) bool {
    const goes_with_function = value.is == .local and value.is.local.owned;
    return !goes_with_function and needsCopy(value);
}

fn isPlace(value: *const Expr) bool {
    return switch (value.is) {
        .local, .before, .constant, .item, .case_field, .as, .held, .inside_state, .in_state => true,
        .field => |field| isPlace(field.of),
        .some => |some| isPlace(some.of),
        .entry => |entry| isPlace(entry.of) or (entry.default != null and isPlace(entry.default.?)),
        .convert => |value_| isPlace(value_),
        .choice => |choice| isPlace(choice.yes) or isPlace(choice.no),
        .missing => |missing| isPlace(missing.of) or givesPlace(missing.then),
        .failed => |failed| givesPlace(failed.then),
        .there => |there| isPlace(there.then),
        // What is written in Zig may give a part of what it was given.
        .call => |call| call.function.native,
        .match => |match| for (match.arms) |arm| {
            if (givesPlace(arm.body)) break true;
        } else false,
        .questions => |questions| for (questions) |question| {
            if (givesPlace(question.body)) break true;
        } else false,
        else => false,
    };
}

fn givesPlace(block: code.Block) bool {
    return block.value != null and isPlace(block.value.?);
}

/// It is only looked at, while something that stands beside it changes the place that it is in.
pub fn isDisturbedBy(value: *const Expr, beside: []const *const Expr) bool {
    if (isSmall(value.type) or !isPlace(value)) return false;
    var changing: Changing = .{ .looked_at = value };
    for (beside) |other| try changing.value(other);
    return changing.found;
}

/// The same for what a call receives. The call itself may change the value that it is called on.
pub fn isDisturbedIn(call: @FieldType(Expr.Is, "call"), value: *const Expr) bool {
    if (isDisturbedBy(value, call.values)) return true;
    const self = call.self orelse return false;
    if (isDisturbedBy(value, &.{self})) return true;
    return call.function.changes_self and value != self and !isSmall(value.type) and isPlace(value) and looksAt(value, changes.rootOf(self));
}

/// Looks for whatever changes the place of `looked_at`.
const Changing = struct {
    looked_at: *const Expr,
    found: bool = false,

    pub fn value(self: *Changing, other: *const Expr) error{}!void {
        const changed = switch (other.is) {
            .lend => |place| place,
            .call => |call| if (call.function.changes_self) call.self else null,
            else => null,
        };
        if (changed) |place| if (looksAt(self.looked_at, changes.rootOf(place)) or changes.mayMeet(place, self.looked_at)) {
            self.found = true;
        };
        const others_work = other.is == .wait or (other.is == .call and other.is.call.function.waits);
        if (others_work and changes.mayMeet(null, self.looked_at)) self.found = true;
        if (!self.found) try inside.ofValue(other, self);
    }

    pub fn block(self: *Changing, other: code.Block) error{}!void {
        try inside.ofBlock(other, self);
    }
};

fn looksAt(value: *const Expr, local: ?*const Local) bool {
    var looking: Looking = .{ .local = local orelse return false };
    try looking.value(value);
    return looking.found;
}

const Looking = struct {
    local: *const Local,
    found: bool = false,

    pub fn value(self: *Looking, other: *const Expr) error{}!void {
        switch (other.is) {
            .local => |local| {
                if (local == self.local) self.found = true;
                if (local.part_of) |place| try self.value(place);
            },
            // It may be the same place, and is seldom changed while it is used.
            .before => self.found = true,
            else => try inside.ofValue(other, self),
        }
    }

    pub fn block(self: *Looking, other: code.Block) error{}!void {
        try inside.ofBlock(other, self);
    }
};

/// `list[0].add(more(&list))` moves the list while Zig already knows where its first item was.
pub fn mayLosePlace(call: @FieldType(Expr.Is, "call")) bool {
    var changes_item = call.self != null and call.function.changes_self and isInside(call.self.?);
    for (call.values) |value| {
        if (value.is == .lend and isInside(value.is.lend)) changes_item = true;
    }
    if (!changes_item) return false;
    for (call.values) |value| if (value.is != .lend and !isStill(value)) return true;
    return false;
}

/// Somewhere in a list or map, which may move.
fn isInside(place: *const Expr) bool {
    return switch (place.is) {
        .item, .entry => true,
        .field => |field| isInside(field.of),
        else => false,
    };
}

/// Working it out changes nothing.
fn isStill(value: *const Expr) bool {
    return switch (value.is) {
        .whole, .decimal, .text, .letter, .boolean, .null, .local, .constant => true,
        .field => |field| isStill(field.of),
        .convert, .minus, .not => |value_| isStill(value_),
        .two => |two| isStill(two.left) and isStill(two.right),
        else => false,
    };
}

fn isSmall(type_: *const Type) bool {
    return switch (type_.is) {
        .number, .letter, .boolean, .text, .interface, .function, .range => true,
        else => false,
    };
}
