//! Draws over a finished picture, at places in the world that its camera saw.
const std = @import("std");
const math = @import("math");
const Camera = @import("bridge").Camera;
const V3 = math.V3;

const Color = [3]u8;
const Dot = [2]f32;

pub const Pen = struct {
    /// Red, green, blue and alpha.
    pixels: []u8,
    width: u32,
    height: u32,
    camera: Camera,

    pub fn line(self: Pen, from: V3, to: V3, color: Color) void {
        const begin = self.see(from) orelse return;
        const end = self.see(to) orelse return;
        const steps = @min(4000, @max(@abs(end[0] - begin[0]), @abs(end[1] - begin[1])) + 1);
        var step: f32 = 0;
        while (step <= steps) : (step += 1) {
            const part = step / steps;
            self.dot(.{ begin[0] + (end[0] - begin[0]) * part, begin[1] + (end[1] - begin[1]) * part }, color);
        }
    }

    pub fn ring(self: Pen, around: V3, color: Color) void {
        const middle = self.see(around) orelse return;
        const radius = @as(f32, @floatFromInt(self.height)) / 40;
        const dots = 200;
        for (0..dots) |i| {
            const angle = @as(f32, @floatFromInt(i)) * 2 * std.math.pi / dots;
            self.dot(.{ middle[0] + @cos(angle) * radius, middle[1] + @sin(angle) * radius }, color);
        }
    }

    /// Nothing for what is behind the camera.
    fn see(self: Pen, place: V3) ?Dot {
        const forward = math.aim(self.camera.yaw, self.camera.pitch);
        const right = math.normalize(math.cross(forward, .{ 0, 1, 0 }));
        const up = math.cross(right, forward);
        const way = place - @as(V3, self.camera.position);
        const depth = math.dot(way, forward);
        if (depth < 0.05) return null;

        const half: Dot = .{ @as(f32, @floatFromInt(self.width)) / 2, @as(f32, @floatFromInt(self.height)) / 2 };
        const size = half[1] / (@tan(self.camera.view * 0.5) * depth);
        return .{ half[0] + math.dot(way, right) * size, half[1] - math.dot(way, up) * size };
    }

    /// Three pixels wide.
    fn dot(self: Pen, at: Dot, color: Color) void {
        for (0..3) |down| {
            for (0..3) |along| {
                const x = at[0] + @as(f32, @floatFromInt(along)) - 1;
                const y = at[1] + @as(f32, @floatFromInt(down)) - 1;
                const is_inside = x >= 0 and y >= 0 and x < @as(f32, @floatFromInt(self.width)) and y < @as(f32, @floatFromInt(self.height));
                if (!is_inside) continue;
                const pixel = (@as(usize, @intFromFloat(y)) * self.width + @as(usize, @intFromFloat(x))) * 4;
                self.pixels[pixel..][0..3].* = color;
            }
        }
    }
};
