//! What one push does to still, deep water: it sends out a ring, and the long waves of it run ahead of the short ones. Counted in the
//! size of the push, this depends only on how far away and how long ago it was, so one table answers for every push there can be (linear
//! waves, equation 8 in Colen and Kolomeisky, "Kelvin-Froude wake patterns of a traveling pressure disturbance", 2020).
const std = @import("std");
const layout = @import("layout.zig");

const places = layout.ring_places;
const ages = layout.ring_ages;
const far: f32 = layout.ring_far;
const long: f32 = layout.ring_long;

pub const Rings = extern struct {
    /// How far the water goes down there. All places of the first age, then those of the next.
    down: [ages * places]f32,

    /// Adds up waves of all lengths. A round push of size 1 hardly makes any that turn more than `shortest` radians on its size.
    pub fn make(self: *Rings) void {
        const waves = 256;
        const shortest = 4.2;
        const step: f32 = shortest / @as(f32, waves);
        const round: Bessel = .init(shortest * far);

        for (0..ages) |age| for (0..places) |place| {
            const time = partOf(age, ages) * long;
            const distance = partOf(place, places) * far;
            var sum: f32 = 0;
            for (0..waves) |number| {
                const wave = (@as(f32, @floatFromInt(number)) + 0.5) * step;
                const root = @sqrt(wave);
                sum += wave * root * @exp(-wave * wave / 2) * round.at(wave * distance) * @sin(root * time);
            }
            self.down[age * places + place] = sum * step;
        };
    }

    fn partOf(index: usize, count: usize) f32 {
        return @as(f32, @floatFromInt(index)) / @as(f32, @floatFromInt(count - 1));
    }

    pub const Answer = struct {
        down: f32,
        /// How that changes with the distance, and with the time.
        outward: f32,
        later: f32,
    };

    /// wakes.slang does the same.
    pub fn at(self: *const Rings, distance: f32, time: f32) Answer {
        const place = @min(distance / far, 0.9999) * (places - 1);
        const age = @min(time / long, 0.9999) * (ages - 1);
        const first: usize = @as(usize, @intFromFloat(age)) * places + @as(usize, @intFromFloat(place));
        const across = place - @floor(place);
        const along = age - @floor(age);

        const now = std.math.lerp(self.down[first], self.down[first + 1], across);
        const next = std.math.lerp(self.down[first + places], self.down[first + places + 1], across);
        const near = std.math.lerp(self.down[first], self.down[first + places], along);
        const farther = std.math.lerp(self.down[first + 1], self.down[first + places + 1], along);
        return .{
            .down = std.math.lerp(now, next, along),
            .outward = (farther - near) * (places - 1) / far,
            .later = (next - now) * (ages - 1) / long,
        };
    }
};

/// The shape of a round wave: the average of straight ones from everywhere.
const Bessel = struct {
    const count = 2048;
    values: [count + 1]f32,
    scale: f32,

    fn init(most: f32) Bessel {
        const directions = 96;
        var self: Bessel = .{ .values = @splat(0), .scale = count / most };
        for (&self.values, 0..) |*value, index| {
            const x = @as(f32, @floatFromInt(index)) / self.scale;
            for (0..directions) |number| {
                const angle = (@as(f32, @floatFromInt(number)) + 0.5) * std.math.pi / directions;
                value.* += @cos(x * @sin(angle)) / directions;
            }
        }
        return self;
    }

    fn at(self: *const Bessel, x: f32) f32 {
        const place = @min(x * self.scale, count - 1);
        const first: usize = @intFromFloat(place);
        return std.math.lerp(self.values[first], self.values[first + 1], place - @floor(place));
    }
};
