//! What a map file says to the game: what stops whoever walks, and everything that the game finds by a name.
const std = @import("std");
const scene = @import("scene");
const physics = @import("physics");
const Places = @import("places.zig").Places;

const most_solids = 1 << 20;

/// Something that stands in the map and has no shape in the file, because the game has it and knows it by the name of its kind. Its size
/// is compared with one as the game has it.
pub const Known = extern struct { position: [3]f32, yaw: f32, size: f32, kind: [12]u8 };

/// The engine fills it before the game starts, and it stays until the next level.
pub const Share = extern struct {
    solids: List(scene.Solid, most_solids),
    groups: List(scene.solids.Group, most_solids * 2),
    planes: List(physics.Plane, most_solids * 8),
    places: Places,
    waters: List(scene.Water, 64),
    loose: List(scene.Loose, 128),
    regions: List(scene.Region, 64),
    known: List(Known, 1 << 14),

    pub fn clear(_: *Share) void {}

    pub fn take(self: *Share, map: scene.Map) error{MapTooBig}!void {
        try self.solids.take(map.list(.solids));
        try self.planes.take(map.list(.faces));
        try self.places.take(map.list(.places));
        try self.waters.take(map.list(.waters));
        try self.loose.take(map.list(.loose));
        try self.regions.take(map.list(.regions));
        self.groups.count = @intCast(scene.solids.arrange(self.solids.items[0..self.solids.count], &self.groups.items));

        self.known.count = 0;
        const kinds = map.list(.kinds);
        for (map.list(.copies)) |copy| {
            const kind = &kinds[copy.kind];
            if (kind.count == 0) try self.known.add(knownFrom(copy, kind.name));
        }
    }

    pub fn walls(self: *const Share) scene.Solids {
        return .{ .list = self.solids.all(), .planes = self.planes.all(), .groups = self.groups.all() };
    }
};

fn knownFrom(copy: scene.Copy, kind: [12]u8) Known {
    return .{
        .position = copy.position,
        .yaw = std.math.atan2(-copy.right[2], copy.right[0]),
        .size = @sqrt(copy.right[0] * copy.right[0] + copy.right[2] * copy.right[2]),
        .kind = kind,
    };
}

/// So many at most, because the memory that two programs share cannot grow.
fn List(comptime Item: type, comptime most: usize) type {
    return extern struct {
        count: u32,
        items: [most]Item,

        const Self = @This();

        pub fn all(self: *const Self) []const Item {
            return self.items[0..self.count];
        }

        fn take(self: *Self, wanted: []const Item) error{MapTooBig}!void {
            if (wanted.len > most) return error.MapTooBig;
            @memcpy(self.items[0..wanted.len], wanted);
            self.count = @intCast(wanted.len);
        }

        fn add(self: *Self, item: Item) error{MapTooBig}!void {
            if (self.count == most) return error.MapTooBig;
            self.items[self.count] = item;
            self.count += 1;
        }
    };
}
