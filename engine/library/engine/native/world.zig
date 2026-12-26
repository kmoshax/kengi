//! Where all things are. A world can be copied whole, to look later at how it was.
const std = @import("std");
const max_players = @import("bridge").max_players;
const At = @import("things.zig").At;

pub const Entity = @import("root").kinds.entity;
/// All entities that the game declares, such as `Player`.
pub const things = Entity.things;

/// Whether there is one for each player.
pub const is_played: [things.len]bool = found: {
    var found: [things.len]bool = undefined;
    for (things, &found) |Known, *is| is.* = Known.is_played;
    break :found found;
};

/// So many can play: whoever joins gets one of every kind that is played.
pub const seats: u32 = fewest: {
    var fewest: u32 = max_players;
    for (things) |Known| if (Known.is_played) {
        fewest = @min(fewest, Known.max);
    };
    break :fewest fewest;
};

pub const World = struct {
    pools: Pools,

    const Pools = @Tuple(&types: {
        var types: [things.len]type = undefined;
        for (things, &types) |Known, *Type| Type.* = Pool(Known);
        break :types types;
    });

    pub inline fn pool(self: *World, comptime Known: type) *Pool(Known) {
        return &self.pools[comptime Known.index()];
    }

    pub fn clear(self: *World) void {
        inline for (things) |Known| {
            for (&self.pool(Known).places) |*place| place.* = .{};
        }
    }
};

/// All places for one of the things.
pub fn Pool(comptime Known: type) type {
    return struct {
        places: [Known.max]Place,

        const Self = @This();

        pub const Place = struct {
            is_taken: bool = false,
            /// It goes as soon as everything that was sent has arrived.
            is_leaving: bool = false,
            life: u16 = 0,
            data: Known.Data = undefined,

            pub fn isThere(self: *const Place) bool {
                return self.is_taken and !self.is_leaving;
            }
        };

        pub inline fn find(self: *Self, wanted: At) ?*Place {
            if (wanted.slot >= Known.max) return null;
            const place = &self.places[wanted.slot];
            return if (place.is_taken and place.life == wanted.life) place else null;
        }

        pub fn at(self: *const Self, slot: usize) At {
            return .{ .thing = Known.index(), .slot = @intCast(slot), .life = self.places[slot].life };
        }

        /// Nothing when every place is taken.
        pub fn add(self: *Self, data: Known.Data) ?At {
            for (&self.places, 0..) |*place, slot| if (!place.is_taken) return self.put(slot, data);
            return null;
        }

        pub fn put(self: *Self, slot: usize, data: Known.Data) At {
            const place = &self.places[slot];
            const life = @max(1, place.life +% 1);
            place.* = .{ .is_taken = true, .life = life, .data = data };
            return self.at(slot);
        }
    };
}
