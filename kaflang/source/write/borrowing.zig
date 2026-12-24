//! Everything is a value in kaflang, and lists share their memory in Zig. This says where a copy is needed so
//! that nobody notices.
const changes = @import("../check/changes.zig");
const code = @import("../check/code.zig");
const program = @import("../check/program.zig");
const Expr = code.Expr;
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
        .local, .before, .constant, .item, .case_field, .as => true,
        .field => |field| isPlace(field.of),
        .some => |some| isPlace(some.of),
        .entry => |entry| isPlace(entry.of) or (entry.default != null and isPlace(entry.default.?)),
        .convert => |inside| isPlace(inside),
        .choice => |choice| isPlace(choice.yes) or isPlace(choice.no),
        .missing => |missing| isPlace(missing.of) or givesPlace(missing.then),
        .failed => |failed| givesPlace(failed.then),
        .there => |there| isPlace(there.then),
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

/// A call that changes a place cannot look at the same place through what it receives.
pub fn isDisturbedBy(value: *const Expr, call: @FieldType(Expr.Is, "call")) bool {
    if (isSmall(value.type) or !isPlace(value)) return false;
    const root = changes.rootOf(value) orelse return false;

    if (call.self) |self| if (call.function.changes_self and changes.rootOf(self) == root) return true;
    for (call.values) |other| {
        if (other.is == .lend and changes.rootOf(other.is.lend) == root) return true;
    }
    return false;
}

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
        .convert, .minus, .not => |inside| isStill(inside),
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
