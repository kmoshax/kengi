const std = @import("std");
const core = @import("core");
const program = @import("root");
const guests = program.kinds.guest.things;

pub const At = struct {
    header: *Header,
    life: u32,

    pub fn isThere(self: At) bool {
        return self.header.is_taken and self.header.life == self.life;
    }

    /// Nothing waits here, so it arrives at once.
    pub fn send(self: At, handler: anytype, given: anytype) void {
        const known = if (@typeInfo(@TypeOf(handler)) == .optional) handler orelse return else handler;
        if (self.isThere()) @call(.auto, known, .{self} ++ given);
    }

    pub fn remove(self: At) void {
        if (self.isThere()) self.header.is_taken = false;
    }
};

const Header = struct { seat: i64 = 0, life: u32 = 0, is_taken: bool = false };

pub fn Thing(comptime Made: type) type {
    return struct {
        at: At,

        const Self = @This();
        pub const is_thing = true;
        pub const table = &Made.table;

        const Place = struct { header: Header = .{}, data: Made.Data = undefined };
        var places: [Made.settings.max]Place = @splat(.{});

        pub fn make(data: Made.Data) Self {
            const place = for (&places, 1..) |*place, seat| {
                if (place.header.is_taken) continue;
                place.header.seat = @intCast(seat);
                break place;
            } else @panic("every seat is taken");
            place.header.is_taken = true;
            place.header.life += 1;
            place.data = data;
            return .{ .at = .{ .header = &place.header, .life = place.header.life } };
        }

        pub fn begin() ?Self {
            return if (@hasDecl(Made, "begin")) make(Made.begin()) else null;
        }

        pub fn held(self: Self) *Made.Data {
            const place: *Place = @alignCast(@fieldParentPtr("header", self.at.header));
            return &place.data;
        }

        pub fn all() core.List(Self) {
            var found: core.List(Self) = .{};
            for (&places) |*place| {
                if (place.header.is_taken) found.append(.{ .at = .{ .header = &place.header, .life = place.header.life } });
            }
            return found;
        }

        pub fn name(_: Self) []const u8 {
            return Made.name;
        }

        pub fn number(self: Self) i64 {
            return self.at.header.seat;
        }
    };
}

pub fn Any(comptime Kind: type) type {
    return struct {
        at: At,
        table: *const Table,

        const Self = @This();
        pub const is_thing = true;
        pub const Table = Kind.Table;
        pub const things = Kind.things;

        pub fn all() core.List(Self) {
            var found: core.List(Self) = .{};
            inline for (things) |Known| {
                var known_things = Known.all();
                defer known_things.drop();
                for (known_things.items) |thing| found.append(.{ .at = thing.at, .table = Known.table });
            }
            return found;
        }

        pub fn known(self: Self, comptime Known: type) ?Known {
            return if (self.table == Known.table) .{ .at = self.at } else null;
        }

        pub fn name(self: Self) []const u8 {
            return self.table.name;
        }

        pub fn number(self: Self) i64 {
            return self.seat();
        }

        pub fn seat(self: Self) i64 {
            return self.at.header.seat;
        }
    };
}

pub fn taken() i64 {
    var all = program.kinds.guest.all();
    defer all.drop();
    return @intCast(all.items.len);
}

/// One of each that needs nothing comes in, and then there are three beats.
pub fn main() void {
    inline for (guests) |Known| {
        if (Known.begin()) |guest| guest.at.send(Known.table.on_enter, .{});
    }
    for (1..4) |count| {
        var all = program.kinds.guest.all();
        defer all.drop();
        for (all.items) |guest| guest.at.send(guest.table.on_beat, .{@as(i64, @intCast(count))});
    }
}
