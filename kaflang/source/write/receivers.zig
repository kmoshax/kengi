//! What a function receives may be lent to it or belong to it. Which one is best shows only when everybody who calls it is
//! known: what is stored is worth having, unless nobody ever gives it away.
const std = @import("std");
const Error = @import("writer.zig").Error;
const Local = @import("../check/program.zig").Local;
const Writer = @import("writer.zig").Writer;

pub const Receivers = struct {
    w: *Writer,
    known: std.AutoArrayHashMapUnmanaged(*const Local, Known) = .empty,

    const Known = struct {
        /// It ends up where it stays.
        is_stored: bool = false,
        /// Somebody gives it something that belongs to nobody else.
        is_given: bool = false,
        /// Somebody else may need it afterwards.
        is_lent: bool = false,
        /// Nobody needs these any more when this one gets them.
        comes_from: std.ArrayList(*const Local) = .empty,
        goes_to: std.ArrayList(*const Local) = .empty,

        fn isWorthHaving(self: Known) bool {
            return self.is_stored and self.is_given;
        }
    };

    pub fn store(self: *Receivers, local: *const Local) Error!void {
        (try self.of(local)).is_stored = true;
    }

    pub fn give(self: *Receivers, local: *const Local) Error!void {
        (try self.of(local)).is_given = true;
    }

    pub fn lend(self: *Receivers, local: *const Local) Error!void {
        (try self.of(local)).is_lent = true;
    }

    /// Of a function that is a value, nobody knows who calls it.
    pub fn giveOrLend(self: *Receivers, local: *const Local) Error!void {
        try self.give(local);
        try self.lend(local);
    }

    pub fn pass(self: *Receivers, from: *const Local, to: *const Local) Error!void {
        try (try self.of(from)).goes_to.append(self.w.arena, to);
        try (try self.of(to)).comes_from.append(self.w.arena, from);
    }

    fn of(self: *Receivers, local: *const Local) Error!*Known {
        const entry = try self.known.getOrPut(self.w.arena, local);
        if (!entry.found_existing) entry.value_ptr.* = .{};
        return entry.value_ptr;
    }

    /// Fills `w.kept`, when everything has been said.
    pub fn decide(self: *Receivers) Error!void {
        try self.spread(.comes_from, storeWhatIsPassed);
        try self.spread(.goes_to, giveWhatWasGiven);
        try self.spread(.goes_to, lendWhatWasLent);

        for (self.known.keys(), self.known.values()) |local, known| {
            if (known.isWorthHaving()) try self.w.kept.put(self.w.arena, local, if (known.is_lent) .maybe else .surely);
        }
    }

    const Direction = enum { comes_from, goes_to };

    /// Whoever learns something tells the next ones, until there is nothing new.
    fn spread(self: *Receivers, comptime direction: Direction, comptime tell: fn (one: *const Known, next: *Known) bool) Error!void {
        var telling: std.ArrayList(*const Known) = .empty;
        for (self.known.values()) |*each| try telling.append(self.w.arena, each);

        while (telling.pop()) |one| {
            for (@field(one, @tagName(direction)).items) |local| {
                const next = self.known.getPtr(local).?;
                if (tell(one, next)) try telling.append(self.w.arena, next);
            }
        }
    }
};

fn storeWhatIsPassed(to: *const Receivers.Known, from: *Receivers.Known) bool {
    if (from.is_stored or !to.is_stored) return false;
    from.is_stored = true;
    return true;
}

fn giveWhatWasGiven(from: *const Receivers.Known, to: *Receivers.Known) bool {
    if (to.is_given or !from.is_given) return false;
    to.is_given = true;
    return true;
}

fn lendWhatWasLent(from: *const Receivers.Known, to: *Receivers.Known) bool {
    if (to.is_lent or (from.isWorthHaving() and !from.is_lent)) return false;
    to.is_lent = true;
    return true;
}
