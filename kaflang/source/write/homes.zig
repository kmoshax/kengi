//! A value that is only looked at, and belongs to nobody yet, gets a home: a variable of Zig that lives until whoever
//! looks at it has finished. Zig gives it back there, also when the function ends in the middle.
const borrowing = @import("borrowing.zig");
const calls = @import("calls.zig");
const changes = @import("../check/changes.zig");
const values = @import("values.zig");
const Error = @import("writer.zig").Error;
const Expr = @import("../check/code.zig").Expr;
const Writer = @import("writer.zig").Writer;

/// Something that a value is made of.
pub const Operand = struct {
    value: *const Expr,
    how: How = .seen,

    pub const How = enum {
        /// Only looked at.
        seen,
        /// The same, and it has to stand somewhere.
        placed,
        /// Whoever receives it drops it, and may have it if it was not lent.
        held,
        /// Belongs to whoever receives it.
        kept,
        /// A place that is changed.
        lent,
    };
};

/// Begins a block of Zig when one of the operands needs a home, and gives them their names. They stand in the order in
/// which they are worked out. `whole` is what they are a part of, if that is a value.
pub fn open(w: *Writer, whole: ?*const Expr, operands: []const Operand) Error!?usize {
    const count = countToName(w, whole, operands);
    if (count == 0) return null;

    const number = w.helper();
    try w.print("(made_{d}: {{ ", .{number});
    try nameAll(w, whole, operands[0..count]);
    try w.print("break :made_{d} ", .{number});
    return number;
}

fn nameAll(w: *Writer, whole: ?*const Expr, operands: []const Operand) Error!void {
    for (operands, 0..) |operand, i| {
        if (operand.how == .lent) {
            try nameWithin(w, operand.value, whole);
            continue;
        }
        const needs_name = needsHome(w, whole, operands, i) or !canWait(w, operand.value, operands[i + 1 ..]);
        if (needs_name) try name(w, operand, whole);
    }
}

/// `text.trimmed().words()` shows parts of what is trimmed, so that lives as long as the words. A block of Zig is open.
pub fn nameBehind(w: *Writer, value: *const Expr) Error!void {
    if (value.is != .call or !calls.mayGivePart(value.is.call.function)) return;
    const operands = try calls.operands(w, value.is.call);
    try nameAll(w, value, operands[0..countToName(w, value, operands)]);
}

/// Written where it is used.
pub fn write(w: *Writer, operand: Operand) Error!void {
    switch (operand.how) {
        .seen, .placed => try values.write(w, operand.value),
        .held => try values.held(w, operand.value),
        .kept => try values.kept(w, operand.value),
        .lent => {
            try w.print("&", .{});
            try values.place(w, operand.value);
        },
    }
}

pub fn close(w: *Writer, opened: ?usize) Error!void {
    if (opened != null) try w.print("; }})", .{});
}

/// Whatever comes before something with a name needs one as well, or it would be worked out too late.
fn countToName(w: *const Writer, whole: ?*const Expr, operands: []const Operand) usize {
    if (mayLosePlace(operands)) return operands.len;
    var count: usize = 0;
    var is_kept = false;
    for (operands, 0..) |operand, i| {
        // Nothing may leave a home before the last one that can end all of this is done.
        const is_too_late = is_kept and borrowing.mayLeave(operand.value);
        if (is_too_late or needsHome(w, whole, operands, i)) count = i + 1;
        const is_given = operand.how == .kept or operand.how == .held;
        if (is_given and borrowing.ownerOf(w, operand.value) != .nobody) is_kept = true;
    }
    return count;
}

fn needsHome(w: *const Writer, whole: ?*const Expr, operands: []const Operand, index: usize) bool {
    const value = operands[index].value;
    return switch (operands[index].how) {
        .seen => borrowing.ownerOf(w, value) == .receiver or looksAround(w, value) or isDisturbed(w, value, whole),
        .placed => true,
        .held => isDisturbed(w, value, whole) or mayBeLost(w, value, operands[index + 1 ..]),
        .kept => mayBeLost(w, value, operands[index + 1 ..]),
        .lent => false,
    };
}

/// The contents of a call, which find what they use where that is. Once they have a name, they are not written again.
fn looksAround(w: *const Writer, value: *const Expr) bool {
    return value.is == .function and value.is.function.is_lent and !w.named.contains(value);
}

/// Nobody has it yet when one of the others leaves.
fn mayBeLost(w: *const Writer, value: *const Expr, later: []const Operand) bool {
    if (borrowing.ownerOf(w, value) == .nobody) return false;
    for (later) |other| if (borrowing.mayLeave(other.value)) return true;
    return false;
}

fn isDisturbed(w: *const Writer, value: *const Expr, whole: ?*const Expr) bool {
    return borrowing.isDisturbedBy(w, value, whole orelse return false);
}

/// `list[0].add(more(&list))` moves the list while Zig already knows where its first item was.
fn mayLosePlace(operands: []const Operand) bool {
    const changes_item = for (operands) |operand| {
        if (operand.how == .lent and isInside(operand.value)) break true;
    } else false;
    if (!changes_item) return false;
    for (operands) |operand| if (operand.how != .lent and !borrowing.isStill(operand.value)) return true;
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

/// It is the same before and after the others are worked out.
fn canWait(w: *const Writer, value: *const Expr, later: []const Operand) bool {
    if (!borrowing.isStill(value)) return false;
    for (later) |other| {
        if (other.how == .lent and borrowing.looksAt(value, other.value)) return false;
        if (borrowing.isChangedBy(w, value, other.value) or borrowing.isTakenBy(w, value, other.value)) return false;
    }
    return true;
}

fn name(w: *Writer, operand: Operand, whole: ?*const Expr) Error!void {
    const value = operand.value;
    if (looksAround(w, value)) {
        const number = try calls.lentInner(w, value.is.function, value.type);
        return w.named.put(w.arena, value, .{ .number = number, .owned = null });
    }
    const owner = borrowing.ownerOf(w, value);
    const needs_own = operand.how == .kept or isDisturbed(w, value, whole);
    const is_own = owner == .receiver or (owner == .other and (needs_own or operand.how == .held));
    if (!needs_own) try nameBehind(w, value);

    const number = w.helper();
    try w.print("{s} at_{d} = ", .{ if (is_own) "var" else "const", number });
    if (!is_own) try values.write(w, value) else if (needs_own) try values.kept(w, value) else try values.held(w, value);
    try w.print("; ", .{});
    if (is_own) try w.print("defer core.drop(&at_{d}); ", .{number});
    const owned: ?Writer.Owned = if (!is_own) null else if (needs_own) .surely else .maybe;
    try w.named.put(w.arena, value, .{ .number = number, .owned = owned });
}

/// Gives a name to every index and key on the way to a place. Nothing in `while_` may change them later.
pub fn nameWithin(w: *Writer, place: *const Expr, while_: ?*const Expr) Error!void {
    switch (place.is) {
        .field => |field| try nameWithin(w, field.of, while_),
        .item => |item| {
            try nameWithin(w, item.of, while_);
            try nameKey(w, item.at, while_);
        },
        .entry => |entry| {
            try nameWithin(w, entry.of, while_);
            try nameKey(w, entry.key, while_);
            if (entry.default) |default| try nameDefault(w, default, while_);
        },
        else => {},
    }
}

/// Something may be stored there twice in a row, and it is only worked out once.
fn nameDefault(w: *Writer, default: *const Expr, while_: ?*const Expr) Error!void {
    const is_written_down = borrowing.isStill(default) and borrowing.ownerOf(w, default) == .nobody;
    if (!is_written_down) try name(w, .{ .value = default, .how = .kept }, while_);
}

fn nameKey(w: *Writer, key: *const Expr, while_: ?*const Expr) Error!void {
    const is_written_out = switch (key.is) {
        .whole, .text => true,
        .case => |case| case.carries.len == 0,
        else => false,
    };
    if (is_written_out) return;
    try name(w, .{ .value = key }, while_);
}
