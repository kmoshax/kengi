//! The shadow maps of the sun or the moon, and those of the rain, which tell what lies under a roof. All of them follow the eye, and each
//! reaches farther than the one before it. The last one is only for what is held right before the eye.
const std = @import("std");
const math = @import("math");
const shaders = @import("shaders");
const vk = @import("vulkan");
const drawing = @import("drawing");
const matrix = @import("view.zig").matrix;
const c = vk.c;
const V3 = math.V3;
const splat = math.splat;

const map_count = shaders.all_maps;
const sun_count = shaders.shadow_maps;
/// So many are made anew for every picture, unless there is no time.
const always = 2;
/// The finest map of the roofs is made anew after so many pictures, and the far one after so many of those.
const roof_pause = 4;
const far_roof_pause = 8;
const depth = shaders.shadow_depth;

pub const Shadows = struct {
    /// The number of the map for what is held right before the eye.
    pub const front = shaders.front_map;

    /// All maps, side by side.
    image: vk.Image,
    maps: [map_count]Map = @splat(.{}),
    /// The maps that are made for this picture.
    due: std.StaticBitSet(map_count) = .empty,

    /// Every map is so many texels wide and high.
    pub fn init(gpu: *vk.Gpu, size: u32) !Shadows {
        const image: vk.Image = try .init(gpu, .{
            .width = size * map_count,
            .height = size,
            .format = drawing.depth_format,
            .usage = c.VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT | c.VK_IMAGE_USAGE_SAMPLED_BIT,
        });
        errdefer image.free(gpu);

        vk.discard(try gpu.beginAlone(), image);
        try gpu.runAlone();
        return .{ .image = image };
    }

    pub fn free(self: *const Shadows, gpu: *vk.Gpu) void {
        self.image.free(gpu);
    }

    /// Chooses the maps to make for picture number `count`, and tells the shaders where each of them is.
    pub fn describe(self: *Shadows, frame: *shaders.Frame, count: u64, share: f32) void {
        const size: f32 = @floatFromInt(self.image.height);
        frame.shadow_texel = 1 / size;

        var reach: f32 = shaders.finest_shadow;
        for (self.maps[0..sun_count], 0..) |*map, number| {
            const is_due = hasTurn(number, count, share) or map.isLeftBehind(frame.eye, reach);
            if (is_due) map.follow(goal(frame, number, reach), frame.sun_direction, reach, size);
            self.due.setValue(number, is_due);
            reach *= shaders.shadow_growth;
        }

        reach = shaders.finest_roof;
        for (self.maps[sun_count..front], sun_count.., 0..) |*map, number, roof| {
            const is_due = frame.weather.is_there != 0 and (roofHasTurn(roof, count) or map.isLeftBehind(frame.eye, reach));
            if (is_due) map.follow(frame.eye, frame.weather.toward_sky, reach, size);
            self.due.setValue(number, is_due);
            reach *= shaders.roof_growth;
        }

        reach = shaders.front_reach;
        const before_eye = @as(V3, frame.eye) + @as(V3, frame.forward) * splat(reach);
        self.maps[front].follow(before_eye, frame.sun_direction, reach, size);
        self.due.set(front);
        for (&frame.suns, self.maps) |*sun, map| sun.* = map.sun;
    }

    /// Never both at once.
    fn roofHasTurn(roof: usize, count: u64) bool {
        const turn = count % (roof_pause * far_roof_pause);
        return if (roof == 0) turn % roof_pause == 0 else turn == roof_pause / 2;
    }

    /// Of the far maps only one is made at a time, and each half as often as the one before it. When there is no time, no picture makes more
    /// than one map: the finest every second time, the next one every fourth, and in between a far one.
    fn hasTurn(number: usize, count: u64, share: f32) bool {
        const has_time = share == 1;
        if (has_time) return number < always or number == farTurn(count);
        return number == switch (count % 4) {
            0, 2 => 0,
            1 => 1,
            else => farTurn(count / 4),
        };
    }

    fn farTurn(count: u64) usize {
        return @min(always + @ctz(count), sun_count - 1);
    }

    /// What is seen lies ahead. The far maps stay around the eye, because it may turn before they are made again.
    fn goal(frame: *const shaders.Frame, number: usize, reach: f32) V3 {
        const ahead = if (number < always) reach * 0.5 else 0;
        return @as(V3, frame.eye) + @as(V3, frame.forward) * splat(ahead);
    }

    /// Where a map is in the image.
    pub fn areaOf(self: *const Shadows, number: usize) c.VkRect2D {
        const size = self.image.height;
        return .{
            .offset = .{ .x = @intCast(number * size) },
            .extent = .{ .width = size, .height = size },
        };
    }
};

const Map = struct {
    middle: V3 = @splat(std.math.inf(f32)),
    /// From the world to the map.
    sun: [16]f32 = undefined,

    fn isLeftBehind(self: *const Map, eye: V3, reach: f32) bool {
        return !(math.length(eye - self.middle) < reach * 0.75);
    }

    /// Goes in whole texels, so that the edges of shadows do not shimmer. While the sun moves on, the map turns around its middle,
    /// so what is near the eye stays where it is.
    fn follow(self: *Map, goal: V3, toward_light: V3, reach: f32, size: f32) void {
        const is_overhead = toward_light[1] > 0.999;
        const side = math.normalize(math.cross(toward_light, if (is_overhead) .{ 0, 0, 1 } else .{ 0, 1, 0 }));
        const top = math.cross(side, toward_light);
        const texel = 2 * reach / size;

        const is_new = !std.math.isFinite(self.middle[0]);
        if (is_new) self.middle = goal;
        const way = goal - self.middle;
        const aside = @round(math.dot(way, side) / texel) * texel;
        const above = @round(math.dot(way, top) / texel) * texel;
        self.middle += side * splat(aside) + top * splat(above) + toward_light * splat(math.dot(way, toward_light));

        const axes = [4]V3{ side / splat(reach), top / splat(reach), toward_light / splat(-2 * depth), splat(0) };
        self.sun = matrix(axes, .{ 0, 0, 0.5, 1 }, self.middle);
    }
};
