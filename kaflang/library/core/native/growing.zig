//! What `+` and `+=` do with lists and texts.
const std = @import("std");
const process = @import("process.zig");
const show = @import("show.zig");
const Text = @import("text.zig").Text;

/// `a + b`. Lists that somebody still needs are lent, and the others are used up.
pub fn joined(lists: anytype) @TypeOf(lists[0]) {
    const is_used_up = lists[0].capacity > 0;
    var whole: @TypeOf(lists[0]) = if (is_used_up) lists[0] else .{};
    inline for (lists, 0..) |list, i| {
        if (i > 0 or !is_used_up) whole.join(list);
    }
    return whole;
}

/// `place += more`. It is used up unless it was lent.
pub fn grow(place: anytype, more: anytype) void {
    if (@TypeOf(place.*) != Text) return place.join(more);
    if (@TypeOf(more) == Text) {
        var letters = more;
        place.grow(letters.slice());
        return letters.drop();
    }
    const scratch = process.beginText();
    show.plain(scratch, more) catch @panic("there is no memory left");
    place.grow(process.written());
}
