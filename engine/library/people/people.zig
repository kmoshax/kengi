//! Tells the engine which people to draw. It moves their bones, hair and faces itself.
const std = @import("std");
const engine = @import("engine");
const math = @import("math");
const shared = engine.shared;
const DrawBody = std.meta.Child(@TypeOf(shared.*.pieces.people.shown()));
const Grip = @FieldType(DrawBody, "right_hand");

pub fn count() i64 {
    return shared.*.pieces.people.model_count;
}

pub fn drawPerson(person: anytype) void {
    var body: DrawBody = .{
        .key = painter() orelse return,
        .model = modelOf(person.model),
        .somebody = somebodyOf(person.face),
        .tone = toneOf(person.tone),
        .feet = near(person.feet),
        .yaw = @floatCast(person.look.yaw),
        .pitch = @floatCast(person.look.pitch),
        .velocity = near(person.velocity),
        .grounded = person.grounded,
        .eyes = @floatCast(person.eyes orelse 0),
        .limp = person.limp,
        .mood = switch (person.mood) {
            .calm => .neutral,
            inline else => |mood| @field(@FieldType(DrawBody, "mood"), @tagName(mood)),
        },
        .push = near(person.pushed),
        .leans = @floatCast(person.leans),
    };
    if (person.holds) |held| give(&body, held);
    if (person.climbs) |ladder| climb(&body, ladder);
    if (person.sits) |chair| sit(&body, chair);
    show(body);
}

pub fn drawArms(arms: anytype) void {
    var body: DrawBody = .{
        .key = painter() orelse return,
        .model = modelOf(arms.model),
        .somebody = somebodyOf(arms.face),
        .tone = toneOf(arms.tone),
        .feet = near(arms.eye),
        .yaw = @floatCast(arms.look.yaw),
        .pitch = @floatCast(arms.look.pitch),
        .velocity = @splat(0),
        .only_arms = true,
    };
    give(&body, arms.holds);
    if (arms.climbs) |ladder| climb(&body, ladder);
    show(body);
}

pub fn placeOfFallen() ?@Vector(3, f64) {
    const hips = shared.*.pieces.people.hipsOf(painter() orelse return null) orelse return null;
    return @as(math.V3, hips);
}

/// Nothing while there is no picture to draw in, or nobody to draw.
fn painter() ?u32 {
    const canvas = engine.canvas() orelse return null;
    return if (shared.*.pieces.people.model_count > 0) canvas.painter else null;
}

fn modelOf(model: anytype) u32 {
    return @intCast(@mod(model.number, shared.*.pieces.people.model_count));
}

fn somebodyOf(face: i64) u32 {
    return @intCast(@mod(face, std.math.maxInt(u32)));
}

fn toneOf(tone: ?f64) f32 {
    return @floatCast(std.math.clamp(tone orelse return -1, 0, 1));
}

fn show(body: DrawBody) void {
    const people = &shared.*.pieces.people;
    const place = shared.*.takePlace(.people, &people.bodies, &people.body_count) orelse return;
    place.* = body;
}

fn give(body: *DrawBody, held: anytype) void {
    body.held = near(held.begin);
    body.held_yaw = @floatCast(held.along.yaw);
    body.held_pitch = @floatCast(held.along.pitch);
    body.held_roll = @floatCast(held.along.roll);
    if (held.right) |grip| body.right_hand = gripOf(grip);
    if (held.left) |grip| body.left_hand = gripOf(grip);
}

fn climb(body: *DrawBody, ladder: anytype) void {
    body.climbs = true;
    body.ladder = .{
        .middle = near(ladder.middle),
        .yaw = @floatCast(ladder.facing.yaw),
        .wide = @floatCast(ladder.wide),
        .long = @floatCast(ladder.long),
        .gap = @floatCast(ladder.gap),
    };
}

fn sit(body: *DrawBody, chair: anytype) void {
    body.sits = true;
    body.seat = .{
        .place = near(chair.place),
        .yaw = @floatCast(chair.facing.yaw),
        .pitch = @floatCast(chair.facing.pitch),
        .roll = @floatCast(chair.facing.roll),
        .foot = near(chair.foot),
        .leans = @floatCast(chair.leans),
    };
}

fn gripOf(grip: anytype) Grip {
    return .{
        .is_closed = true,
        .place = near(grip.place),
        .thick = @floatCast(grip.thick),
        .deep = @floatCast(grip.deep orelse 0),
        .stands = @floatCast(grip.stands),
        .over = @floatCast(grip.over),
        .tips = @floatCast(grip.tips),
        .points_at = if (grip.pointsAt) |place| near(place) else @splat(0),
        .points = grip.pointsAt != null,
    };
}

fn near(place: @Vector(3, f64)) [3]f32 {
    return @as(math.V3, @floatCast(place));
}
