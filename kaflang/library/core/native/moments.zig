//! What was removed goes once nobody is left who may still know it. Whoever begins something belongs to a moment, and a
//! new one begins with everything that is removed. When nobody is left from the first moments, what was removed in them goes.
//! Known as epochs, from Keir Fraser's "Practical lock-freedom" (2004).
const std = @import("std");
const process = @import("process.zig");
const lasting = process.lasting;

/// Something that can go.
pub const Leaving = struct { next: ?*Leaving = null, leave: *const fn (*Leaving) void };

/// How many moments were before it.
pub const Moment = enum(u64) { _ };

const Known = struct {
    /// Who began in it, and has not finished.
    count: usize = 0,
    removed: ?*Leaving = null,
};

/// Those that are not over. The last one is now, and nothing was removed in it.
var known: std.ArrayList(Known) = .empty;
var over_count: u64 = 0;

/// It is given back with `finish`.
pub fn begin() Moment {
    if (known.items.len == 0) addMoment(.{});
    return join(@fromBackingInt(over_count + known.items.len - 1));
}

/// Knows what somebody else knows who has not finished.
pub fn join(moment: Moment) Moment {
    of(moment).count += 1;
    return moment;
}

pub fn finish(moment: Moment) void {
    of(moment).count -= 1;
    letGo();
}

pub fn remove(what: *Leaving) void {
    // Whoever begins from now on does not know it.
    const is_known_now = known.items.len > 0 and known.items[known.items.len - 1].count > 0;
    if (is_known_now) addMoment(.{});
    if (known.items.len < 2) return what.leave(what);

    const before = &known.items[known.items.len - 2];
    what.next = before.removed;
    before.removed = what;
}

pub fn end() void {
    known.deinit(lasting);
}

fn of(moment: Moment) *Known {
    return &known.items[@intCast(@backingInt(moment) - over_count)];
}

fn addMoment(new: Known) void {
    known.append(lasting, new) catch @panic("there is no memory left");
}

fn letGo() void {
    var count: usize = 0;
    while (count + 1 < known.items.len and known.items[count].count == 0) : (count += 1) {
        var next = known.items[count].removed;
        while (next) |what| {
            next = what.next;
            what.leave(what);
        }
    }
    known.replaceRangeAssumeCapacity(0, count, &.{});
    over_count += count;
}
