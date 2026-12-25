//! Tells the engine which people to draw. It moves their bones, hair and faces itself.
const std = @import("std");
const engine = @import("engine");
const math = @import("math");
const shared = engine.shared;

pub fn count() i64 {
    return shared.*.pieces.people.model_count;
}

pub fn drawPerson(person: anytype) void {
    const canvas = engine.canvas() orelse return;
    const people = &canvas.shared.pieces.people;
    if (people.model_count == 0 or people.body_count == people.bodies.len) return;

    const body = &people.bodies[people.body_count];
    people.body_count += 1;
    body.* = .{
        .key = canvas.painter,
        .model = @intCast(@mod(person.model, people.model_count)),
        .feet = near(person.feet),
        .yaw = @floatCast(person.look.yaw),
        .pitch = @floatCast(person.look.pitch),
        .velocity = near(person.velocity),
        .grounded = person.grounded,
        .bent = part(person.bent),
        .limp = person.limp,
        .push = near(person.pushed),
    };
    if (person.holds) |bar| {
        body.holds_bar = true;
        body.bar = near(bar.shoulder);
        body.bar_yaw = @floatCast(bar.along.yaw);
        body.bar_pitch = @floatCast(bar.along.pitch);
        body.right_hand = grip(bar.right);
        body.left_hand = grip(bar.left);
    }
}

fn grip(from: anytype) @FieldType(@TypeOf(shared.*.pieces.people.bodies[0]), "right_hand") {
    return .{ .far = @floatCast(from.far), .up = @floatCast(from.up), .thick = @floatCast(from.thick) };
}

fn near(place: @Vector(3, f64)) [3]f32 {
    return @as(math.V3, @floatCast(place));
}

fn part(value: f64) f32 {
    return @floatCast(std.math.clamp(value, 0, 1));
}
