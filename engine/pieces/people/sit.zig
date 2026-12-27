//! Somebody who sits: hips and feet are where the seat has room for them, and all of it leans as the seat does. Back and head turn toward
//! where they look, as far as that goes.
const std = @import("std");
const math = @import("math");
const share = @import("share.zig");
const Body = @import("body.zig").Body;
const limbs = @import("limbs.zig");
const Side = @import("steps.zig").Side;
const rotation = math.rotation;
const V3 = math.V3;
const mul = rotation.mul;
const rx = rotation.rx;
const ry = rotation.ry;
const splat = math.splat;

/// How far they turn to look aside, in radians. The back does this part of it.
const widest = 1.9;
const by_back = 0.55;
const most_by_head = 1.25;

/// How the seat is turned, seen from the front of whoever sits there.
fn turnOf(body: *const Body, seat: share.Seat) rotation.Q {
    return mul(ry(-body.yaw), rotation.ofAngles(.{ .yaw = seat.yaw, .pitch = seat.pitch, .roll = seat.roll }));
}

pub fn placeHips(body: *Body, seat: share.Seat) void {
    const model = body.model;
    const turn = turnOf(body, seat);
    body.hips = body.toModel(seat.place) - model.rest[model.node(.hips).?].p;
    body.turnBone(.hips, turn);
}

/// `shoulders` is where the hands turn them, for whoever holds something with one hand on each side, and `held` how much they do that.
pub fn moveBack(body: *Body, look: share.DrawBody, breath: f32, shoulders: f32, held: f32) void {
    const aside = math.clamp(rotation.shortest(look.yaw - body.yaw), -widest, widest);
    const pitch = math.clamp(look.pitch, -0.9, 0.9);
    const bows = look.seat.leans;
    const side, const up = body.gaze.head;

    const back = std.math.lerp(aside * by_back, shoulders, held);
    const head = math.clamp(aside - back, -most_by_head, most_by_head);
    body.turnBone(.spine, mul(ry(back * 0.5), rx(-bows * 0.6 + pitch * 0.1 + breath * 0.008)));
    body.turnBone(.chest, mul(ry(back * 0.5), rx(-bows * 0.4 + pitch * 0.15 + breath * 0.012)));
    body.turnBone(.neck, mul(ry(head * 0.4 + side * 0.4), rx(bows * 0.4 + pitch * 0.3 + up * 0.4)));
    body.turnBone(.head, mul(ry(head * 0.6 + side * 0.6), rx(bows * 0.6 + pitch * 0.4 + up * 0.6)));
}

/// The feet go where the seat says, and the knees are up and ahead of them.
pub fn reach(body: *Body, seat: share.Seat) void {
    const turn = turnOf(body, seat);
    const begin = body.toModel(seat.place);
    for ([_]Side{ .left, .right }) |side| {
        const aside = -side.sign() * seat.foot[0];
        const place = begin + rotation.turn(turn, V3{ aside, seat.foot[1], -seat.foot[2] }) / splat(body.model.scale);
        limbs.bend(body, side.leg(), .{
            .place = place,
            .turn = turn,
            .bends_toward = rotation.turn(turn, .{ -side.sign() * 0.25, 1, -1 }),
        });
    }
}
