//! Where which part is drawn, so that a ray finds what lies at a place.
const math = @import("math");
const shaders = @import("shaders");
const drawing = @import("drawing");
const blocks = @import("blocks");
const layout = blocks.layout;
const Node = @import("block_choice").Node;
const Key = blocks.Key;
const V3 = math.V3;

const wide = layout.places_wide;

pub const Places = struct {
    eye: V3,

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
