//! How the game's code reaches the things in the world.
const std = @import("std");
const core = @import("core");
const Angles = @import("math").rotation.Angles;
const anglesOf = @import("blend.zig").anglesOf;
const around = @import("around.zig");
const messages = @import("messages.zig");
const work = @import("work.zig");
const worlds = @import("world.zig");
const things = worlds.things;

/// Which thing is meant, in every copy of the world and on every computer. It stays that one, also when somebody else has its
/// place later.
pub const At = struct {
    /// Which of `things` it is, and its place among them.
    thing: u16,
    slot: u16,
    /// Another one for each that has the place. 0 is nobody.
    life: u16,

    /// Asked at every look into something, so nothing general is good enough.
    pub inline fn is(self: At, other: At) bool {
        return self.slot == other.slot and self.thing == other.thing and self.life == other.life;
    }

    pub fn isThere(self: At) bool {
        const world = work.worldOf(self);
        inline for (things, 0..) |Known, index| if (self.thing == index) {
            const place = world.pool(Known).find(self) orelse return false;
            return !place.is_leaving;
        };
        return false;
    }

    /// It arrives after everything has had its update. Nothing happens where nobody handles it.
    pub fn send(self: At, handler: anytype, given: anytype) void {
        messages.send(self, handler, given);
    }

    /// Stays for the answer.
    pub fn wait(self: At, handler: anytype, given: anytype) work.Answer(@TypeOf(handler)) {
        if (!self.isThere()) @panic("nobody is there to answer");
        if (work.isBusy(self)) @panic("two that wait for each other would wait forever");
        return work.ask(self, handler, given);
    }

    /// It goes when everything that was sent has arrived.
    pub fn remove(self: At) void {
        messages.remove(self);
    }
};

pub const Bounds = struct { center: @Vector(3, f64), size: @Vector(3, f64), facing: Angles };

/// Where somebody is and how large, as the game says in `bounds`. Nothing for whoever has none.
pub fn boundsOf(comptime Known: type, at: At) ?Bounds {
    inline for (@typeInfo(@TypeOf(Known.table.*)).@"struct".field_names) |name| {
        const question = @field(Known.table, name);
        if (comptime !answersWithBounds(@TypeOf(question))) continue;
        const box = work.ask(at, question, .{}) orelse return null;
        return .{ .center = box.center, .size = box.size, .facing = anglesOf(box.facing) };
    }
    return null;
}

fn answersWithBounds(comptime Question: type) bool {
    if (@typeInfo(Question) != .pointer or @typeInfo(std.meta.Child(Question)) != .@"fn") return false;
    const Answer = @typeInfo(std.meta.Child(Question)).@"fn".return_type orelse return false;
    if (@typeInfo(Answer) != .optional) return false;
    const Box = std.meta.Child(Answer);
    return @typeInfo(Box) == .@"struct" and @hasField(Box, "center") and @hasField(Box, "isSolid");
}

/// `Made` says what one holds, what it is called, and how it answers.
pub fn Thing(comptime Made: type) type {
    return struct {
        at: At,

        const Self = @This();
        pub const is_thing = true;
        pub const Data = Made.Data;
        pub const table = &Made.table;
        pub const word = Made.name;
        pub const max: u16 = Made.settings.max;
        /// Somebody plays it, so its slot is theirs.
        pub const is_played = Made.table.on_join != null;

        /// What the last one held for which there was no place, or that was only a guess. Nobody else ever sees it.
        var imagined: Data = undefined;

        pub fn index() u16 {
            inline for (things, 0..) |Known, i| if (Known == Self) return i;
            unreachable;
        }

        pub fn make(data: Data) Self {
            imagined = data;
            const nobody: Self = .{ .at = .{ .thing = index(), .slot = 0, .life = 0 } };
            if (work.current.is_guess) return nobody;
            const at = work.now.pool(Self).add(data) orelse {
                work.shared.dropped += 1;
                return nobody;
            };
            around.came(at);
            return .{ .at = at };
        }

        /// Whether every field has a value to begin with, so that `begin` knows what somebody has who has just come.
        pub const can_begin = @hasDecl(Made, "begin");
        pub const begin = Made.begin;

        pub fn held(self: Self) *Data {
            if (self.at.life == 0) return &imagined;
            const place = work.worldOf(self.at).pool(Self).find(self.at) orelse @panic("this " ++ word ++ " is gone");
            return &place.data;
        }

        pub fn all() core.List(Self) {
            var found: core.List(Self) = .{};
            const pool = work.current.others.pool(Self);
            for (&pool.places, 0..) |*place, slot| {
                if (place.isThere()) found.append(.{ .at = pool.at(slot) });
            }
            return found;
        }

        pub fn name(_: Self) []const u8 {
            return word;
        }

        pub fn number(self: Self) u32 {
            return self.at.slot;
        }
    };
}

/// Any thing of the kind. The table says how it answers.
pub fn Any(comptime Kind: type) type {
    return struct {
        at: At,
        table: *const Table,

        const Self = @This();
        pub const is_thing = true;
        pub const Table = Kind.Table;
        pub const things = Kind.things;

        /// First all of the first thing, by their slots.
        pub fn all() core.List(Self) {
            var found: core.List(Self) = .{};
            inline for (Kind.things) |Known| {
                for (Known.all().items) |thing| found.append(.of(thing.at));
            }
            return found;
        }

        pub fn of(at: At) Self {
            inline for (Kind.things, 0..) |Known, index| if (at.thing == index) return .{ .at = at, .table = Known.table };
            unreachable;
        }

        /// `entity as? Player`
        pub fn known(self: Self, comptime Known: type) ?Known {
            return if (self.table == Known.table) .{ .at = self.at } else null;
        }

        pub fn name(self: Self) []const u8 {
            return self.table.name;
        }

        pub fn number(self: Self) u32 {
            return self.at.slot;
        }

        pub fn slot(self: Self) i64 {
            return self.at.slot;
        }

        pub fn isLocal(self: Self) bool {
            return work.isLocal(self.at);
        }
    };
}
