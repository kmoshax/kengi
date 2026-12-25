//! Tells the engine which people to draw. It moves their bones, hair and faces itself.
const std = @import("std");
const engine = @import("engine");
const math = @import("math");
const shared = engine.shared;

pub fn count() i64 {
    return shared.*.model_count;
}

pub fn drawPerson(person: anytype) void {
    const canvas = engine.canvas() orelse return;
    const model_count = canvas.shared.model_count;
    if (model_count == 0 or canvas.shared.body_count == canvas.shared.bodies.len) return;

    const body = &canvas.shared.bodies[canvas.shared.body_count];
    canvas.shared.body_count += 1;
    body.* = .{
        .key = canvas.painter,
        .model = @intCast(@mod(person.model, model_count)),
        .feet = near(person.feet),
        .yaw = @floatCast(person.look.yaw),
        .pitch = @floatCast(person.look.pitch),
        .velocity = near(person.velocity),
        .grounded = person.grounded,
        .bent = part(person.bent),
        .lying = part(person.lying),
        .push = near(person.pushed),
    };
    if (person.holds) |bar| {
        body.holds_bar = true;
        body.bar = near(bar.shoulder);
        body.right_hand = @floatCast(bar.right);
        body.left_hand = @floatCast(bar.left);
    }
}

fn near(place: @Vector(3, f64)) [3]f32 {
    return @as(math.V3, @floatCast(place));
}

fn part(value: f64) f32 {
    return @floatCast(std.math.clamp(value, 0, 1));
}
