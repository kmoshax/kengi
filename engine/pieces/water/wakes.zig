//! Maps of the wakes around the eye, worked out anew for every picture from the pushes. Each lies on a grid that never moves.
const shaders = @import("shaders");
const vk = @import("vulkan");
const drawing = @import("drawing");
const layout = @import("water").layout;
const Rings = @import("water").Rings;
const Share = @import("water").Share;

/// As in the shader.
const at_once = 8;
const map_pixels = layout.wake_side * layout.wake_side;

pub const Wakes = struct {
    maps: [layout.wake_maps]drawing.Painting,
    numbers: [layout.wake_maps]u32,
    rings: vk.Buffer(f32),
    /// In this picture.
    count: u32 = 0,

    pub fn init(shot: *const drawing.Shot, rings: *const Rings) !Wakes {
        var self: Wakes = .{ .maps = undefined, .numbers = undefined, .rings = try .with(shot.gpu, &rings.down) };
        for (&self.maps, &self.numbers) |*map, *number| {
            map.* = try .init(shot.gpu, layout.wake_side, 1);
            number.* = try shot.bindings.add(shot.gpa, shot.gpu, map.image);
        }
        return self;
    }

    pub fn free(self: *const Wakes, gpu: *vk.Gpu) void {
        for (self.maps) |map| map.free(gpu);
        self.rings.free(gpu);
    }

    pub fn describe(self: *Wakes, sea: *layout.Sea, share: *const Share, time: f32, room: *drawing.Room) !void {
        const list = room.take(layout.Push, layout.most_pushes) orelse return error.NoRoom;
        self.count = @intCast(share.pushes.describe(list.items, time).len);
        sea.pushes = list.address;
        sea.push_count = self.count;
        sea.rings = self.rings.address;
        sea.wake_pictures = self.numbers;
        for (&sea.wakes, self.maps) |*wakes, map| wakes.* = map.pixels.address.as(layout.Pixel);
    }

    pub fn work(self: *const Wakes, commands: vk.c.VkCommandBuffer, pipeline: vk.c.VkPipeline) void {
        if (self.count == 0) return;
        vk.compute(commands, pipeline, layout.wake_side / at_once, layout.wake_side / at_once * layout.wake_maps);
        for (self.maps) |map| map.show(commands);
    }
};
