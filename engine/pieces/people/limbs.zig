//! Arms and legs: brings their end to a place, and bends the joint in between.
const std = @import("std");
const math = @import("math");
const Body = @import("body.zig").Body;
const Bone = @import("parts.zig").Bone;
const rotation = math.rotation;
const Q = rotation.Q;
const V3 = math.V3;
const mul = rotation.mul;
const mix = rotation.mix;
const back = rotation.back;
const splat = math.splat;

pub const Limb = struct { upper: Bone, lower: Bone, end: Bone };

/// All of it is in the space of the model.
pub const Goal = struct {
    place: V3,
    /// How the end is turned from the way it rests.
    turn: Q,
    /// Where the elbow or the knee points.
    bends_toward: V3,
    /// How much of this happens, from 0 to 1.
    amount: f32 = 1,
};

pub fn length(body: *const Body, limb: Limb) f32 {
    const upper, const lower = lengths(body, limb);
    return upper + lower;
}

/// From the beginning to the joint in between, and from there to the end.
pub fn lengths(body: *const Body, limb: Limb) [2]f32 {
    const model = body.model;
    const begin = model.rest[model.node(limb.upper).?].p;
    const middle = model.rest[model.node(limb.lower).?].p;
    const end = model.rest[model.node(limb.end).?].p;
    return .{ math.length(middle - begin), math.length(end - middle) };
}

pub fn bend(body: *Body, limb: Limb, goal: Goal) void {
    const model = body.model;
    const upper = model.node(limb.upper).?;
    const lower = model.node(limb.lower).?;
    const end = model.node(limb.end).?;

    const begin = body.places[upper].p;
    const upper_length = math.length(body.places[lower].p - begin);
    const lower_length = math.length(body.places[end].p - body.places[lower].p);
    const shortest = @abs(upper_length - lower_length) * 1.05 + 1e-4;
    const longest = (upper_length + lower_length) * 0.998;
    const far = math.clamp(math.length(goal.place - begin), shortest, longest);
    const way = math.normalize(goal.place - begin);

    // The angle at the beginning, from the three sides of the triangle.
    const sides = upper_length * upper_length + far * far - lower_length * lower_length;
    const cosine = math.clamp(sides / (2 * upper_length * far), -1, 1);
    const out = math.normalize(goal.bends_toward - way * splat(math.dot(goal.bends_toward, way)));
    const middle = begin + way * splat(upper_length * cosine) + out * splat(upper_length * @sqrt(1 - cosine * cosine));

    point(body, upper, body.places[lower].p - begin, middle - begin, goal.amount);
    point(body, lower, body.places[end].p - body.places[lower].p, begin + way * splat(far) - body.places[lower].p, goal.amount);
    rollAlong(body, lower, end, goal);

    const turned = mul(back(body.above(end).q), mul(goal.turn, model.rest[end].q));
    body.turns[end] = mix(body.turns[end], turned, goal.amount);
    body.placeFrom(@min(end, upper));
}

/// The lower arm turns along with the hand, so that not all of it happens in the wrist.
fn rollAlong(body: *Body, lower: usize, end: usize, goal: Goal) void {
    const share = 0.6;
    const now = body.places[lower].q;
    const missing = mul(goal.turn, back(mul(now, back(body.model.rest[lower].q))));

    const axis = math.normalize(body.places[end].p - body.places[lower].p);
    const around = math.dot(V3{ missing[0], missing[1], missing[2] }, axis);
    // The short way around.
    const angle = 2 * std.math.atan(around / if (@abs(missing[3]) < 1e-6) 1e-6 else missing[3]);

    const rolled = mul(rotation.about(axis, angle * share), now);
    body.turns[lower] = mix(body.turns[lower], mul(back(body.above(lower).q), rolled), goal.amount);
    body.placeFrom(lower);
}

/// Turns a node so that what lay along `was` lies along `goal`.
fn point(body: *Body, n: usize, was: V3, goal: V3, amount: f32) void {
    const turned = mul(rotation.between(math.normalize(was), math.normalize(goal)), body.places[n].q);
    body.turns[n] = mix(body.turns[n], mul(back(body.above(n).q), turned), amount);
    body.placeFrom(n);
}
