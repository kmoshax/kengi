//! Where which part is drawn, so that a ray finds what lies at a place.
const math = @import("math");
const shaders = @import("shaders");
const drawing = @import("drawing");
const blocks = @import("blocks");
const layout = blocks.layout;
const Node = @import("node.zig").Node;
const Key = blocks.Key;
const V3 = math.V3;

const wide = layout.places_wide;

/// A square of parts around the eye. In it parts bring their own water, and outside of it there is the sea.
const Water = struct {
    middle: [2]f32 = .{ 0, 0 },
    size: i32 = 0,
    eye: Key = .none,

    /// Parts from the one that holds the eye to the edge. From everywhere in that part, blocks are whole up to there.
    const parts = 3;

    pub fn holds(self: Water, key: Key) bool {
        return self.size > 0 and key.level == 0 and @abs(key.x - self.eye.x) <= parts and @abs(key.z - self.eye.z) <= parts;
    }

    fn around(eye: V3, chosen: []const *Node) Water {
        const middle = middleKey(eye, 0);
        const x, const z = middle.corner();
        const half = blocks.wide / 2;
        const all: Water = .{
            .middle = .{ @floatFromInt(x + half), @floatFromInt(z + half) },
            .size = blocks.wide * (2 * parts + 1),
            .eye = middle,
        };
        var count: usize = 0;
        for (chosen) |node| count += @intFromBool(all.holds(node.key));
        const is_complete = count == (2 * parts + 1) * (2 * parts + 1);
        return if (is_complete) all else .{};
    }
};

pub const Places = struct {
    eye: V3,
    water: Water,

    pub fn around(eye: V3, chosen: []const *Node) Places {
        return .{ .eye = eye, .water = .around(eye, chosen) };
    }

    /// `Land.places` in layout.zig says what it means.
    pub fn write(self: Places, room: *drawing.Room, shown: []const *Node) ?shaders.At(u32) {
        const list = room.take(u32, wide * wide * blocks.levels) orelse return null;
        var numbers: [wide * wide * blocks.levels]u32 = @splat(layout.no_part);

        for (shown, 0..) |node, number| {
            if (!node.is_chosen or !self.isInside(node.key)) continue;
            numbers[indexOf(node.key)] = @intCast(number);

            var key = node.key;
            while (key.level + 1 < blocks.levels) {
                key = key.parent();
                if (!self.isInside(key)) continue;
                if (numbers[indexOf(key)] == layout.finer_parts) break;
                numbers[indexOf(key)] = layout.finer_parts;
            }
        }
        @memcpy(list.items, &numbers);
        return list.address;
    }

    fn isInside(self: Places, key: Key) bool {
        const middle = middleKey(self.eye, key.level);
        return @abs(key.x - middle.x) < wide / 2 and @abs(key.z - middle.z) < wide / 2;
    }
};

fn middleKey(eye: V3, level: u8) Key {
    return .at(level, @intFromFloat(@floor(eye[0])), @intFromFloat(@floor(eye[2])));
}

fn indexOf(key: Key) usize {
    const x: usize = @intCast(@mod(key.x, wide));
    const z: usize = @intCast(@mod(key.z, wide));
    return x + wide * (z + wide * @as(usize, key.level));
}
