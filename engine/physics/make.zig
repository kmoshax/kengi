//! What kind of vehicle something is, worked out once from the few numbers that somebody says about it.
const std = @import("std");
const math = @import("math");
const Heavy = @import("heavy.zig").Heavy;
const Matrix = @import("matrix.zig").Matrix;
const V3 = math.V3;
const splat = math.splat;

const gravity = 9.81;

/// All places are measured from the middle of its weight: to the right, up and backward.
pub const Make = extern struct {
    mass: f32,
    inertia: [3]f32,
    boxes: [Heavy.most_boxes]Heavy.Piece,
    box_count: u32,
    wheels: [most_wheels]Wheel,
    wheel_count: u32,
    /// How many of them the engine turns.
    driven: f32,
    /// Nothing of it is farther from the middle.
    reach: f32,

    /// In watts, and how fast it goes in the end. Each gear ends at one of these speeds.
    power: f32,
    gears: [most_gears]f32,
    gear_count: u32,
    backward: f32,
    /// What the air takes away of its speed, for each square of that, and what always rubs.
    air: f32,
    rubs: f32,

    /// How quickly the pedal can stop it, and how much of its weight the tyres can hold.
    brake: f32,
    grip: f32,
    /// How far the wheels turn at most, and how far it is from the first axle to the last.
    turns: f32,
    base: f32,
    /// From 0, where it leans in turns as much as it would, to 1, where it does not lean at all.
    steady: f32,
    is_balanced: bool,

    pub const most_wheels = 6;
    pub const most_gears = 6;

    pub const Wheel = extern struct {
        /// Its axle, when the vehicle stands on level ground.
        at: [3]f32,
        radius: f32,
        /// How much of the steering it does. Less than 0 for one behind that turns the other way.
        steers: f32,
        drives: bool,
        /// By the handbrake.
        is_held: bool,
        grip: f32,
        /// How far its spring lets it go up and down.
        up: f32,
        down: f32,
        /// What it carries on level ground, in newtons, and what the spring and the damper add to that.
        load: f32 = 0,
        stiffness: f32 = 0,
        damping: f32 = 0,
        /// The other one of its axle, and how hard the bar between them holds both level.
        partner: i32 = -1,
        bar: f32 = 0,
        inertia: f32 = 0,
    };

    /// What somebody says about it. Places as in `Make`.
    pub const Plan = struct {
        mass: f32,
        boxes: []const Heavy.Piece,
        wheels: []const Wheel,
        power: f32,
        top: f32,
        gears: u32,
        brake: f32,
        grip: f32,
        turns: f32,
        /// How often it would swing in a second, how much of that is damped, and how much of a spring the bars are.
        swings: f32,
        damps: f32,
        bars: f32,
        steady: f32,
        is_balanced: bool,
    };

    pub fn of(plan: Plan) Make {
        var make: Make = .{
            .mass = plan.mass,
            .inertia = inertiaOf(plan),
            .boxes = undefined,
            .box_count = @intCast(plan.boxes.len),
            .wheels = undefined,
            .wheel_count = @intCast(plan.wheels.len),
            .driven = 0,
            .reach = reachOf(plan),
            .power = plan.power,
            .gears = undefined,
            .gear_count = plan.gears,
            .backward = @min(plan.top * 0.3, 8),
            .air = undefined,
            .rubs = 0.12,
            .brake = plan.brake,
            .grip = plan.grip,
            .turns = plan.turns,
            .base = undefined,
            .steady = plan.steady,
            .is_balanced = plan.is_balanced,
        };
        @memcpy(make.boxes[0..plan.boxes.len], plan.boxes);
        @memcpy(make.wheels[0..plan.wheels.len], plan.wheels);
        make.placeGears(plan.top);
        make.placeWheels(plan);
        return make;
    }

    pub fn allWheels(self: *const Make) []const Wheel {
        return self.wheels[0..self.wheel_count];
    }

    pub fn allBoxes(self: *const Make) []const Heavy.Piece {
        return self.boxes[0..self.box_count];
    }

    /// Each gear is so much longer than the one before. The last one is a little too long, so that the air says how fast it goes.
    fn placeGears(self: *Make, top: f32) void {
        const first = top * 0.24;
        const last = top * 1.06;
        for (self.gears[0..self.gear_count], 0..) |*gear, number| {
            const part = if (self.gear_count == 1) 1 else @as(f32, @floatFromInt(number)) / @as(f32, @floatFromInt(self.gear_count - 1));
            gear.* = first * std.math.pow(f32, last / first, part);
        }
        self.air = @max(0.0001, (self.power / top / self.mass - self.rubs) / (top * top));
    }

    fn placeWheels(self: *Make, plan: Plan) void {
        const wheels = self.wheels[0..self.wheel_count];
        var first: f32 = 0;
        var last: f32 = 0;
        const loads = loadsOf(plan);
        for (wheels, loads[0..wheels.len], 0..) |*wheel, load, number| {
            const carries = load / gravity;
            const turn = 2 * std.math.pi * plan.swings;
            wheel.load = load;
            wheel.stiffness = carries * turn * turn;
            wheel.damping = 2 * plan.damps * carries * turn;
            wheel.inertia = 0.012 * self.mass * wheel.radius * wheel.radius;
            wheel.partner = partnerOf(plan.wheels, number);
            wheel.bar = plan.bars * wheel.stiffness;
            self.driven += @floatFromInt(@intFromBool(wheel.drives));
            first = @min(first, wheel.at[2]);
            last = @max(last, wheel.at[2]);
        }
        self.driven = @max(1, self.driven);
        self.base = @max(0.5, last - first);
    }

    fn partnerOf(wheels: []const Wheel, number: usize) i32 {
        const at = wheels[number].at;
        for (wheels, 0..) |other, index| {
            const is_beside = @abs(other.at[2] - at[2]) < 0.1 and @abs(other.at[0] + at[0]) < 0.1;
            if (index != number and is_beside) return @intCast(index);
        }
        return -1;
    }

    /// So that all springs together carry it and none of them tips it over: `load = a + b x + c z` for each wheel.
    fn loadsOf(plan: Plan) [most_wheels]f32 {
        // Wheels in one line say nothing about the other way, and this keeps that part at 0.
        const nearly_nothing = 1e-3;
        var sums: Matrix = .{ .x = @splat(0), .y = .{ 0, nearly_nothing, 0 }, .z = .{ 0, 0, nearly_nothing } };
        for (plan.wheels) |wheel| {
            const row: V3 = .{ 1, wheel.at[0], wheel.at[2] };
            sums.x += row;
            sums.y += row * splat(row[1]);
            sums.z += row * splat(row[2]);
        }
        const plane = sums.inverse().apply(.{ plan.mass * gravity, 0, 0 });
        var loads: [most_wheels]f32 = @splat(0);
        for (plan.wheels, loads[0..plan.wheels.len]) |wheel, *load| load.* = math.dot(plane, V3{ 1, wheel.at[0], wheel.at[2] });
        return loads;
    }

    /// As if its weight lay evenly in the box around all of its boxes.
    fn inertiaOf(plan: Plan) V3 {
        var low: V3 = @splat(0);
        var high: V3 = @splat(0);
        for (plan.boxes) |box| {
            low = @min(low, @as(V3, box.middle) - @as(V3, box.half));
            high = @max(high, @as(V3, box.middle) + @as(V3, box.half));
        }
        const size = high - low;
        const square = size * size;
        return V3{ square[1] + square[2], square[0] + square[2], square[0] + square[1] } * splat(plan.mass / 12);
    }

    fn reachOf(plan: Plan) f32 {
        var reach: f32 = 0;
        for (plan.boxes) |box| reach = @max(reach, math.length(@as(V3, box.middle)) + math.length(@as(V3, box.half)));
        for (plan.wheels) |wheel| reach = @max(reach, math.length(@as(V3, wheel.at)) + wheel.radius + wheel.down + 0.3);
        return reach;
    }
};
