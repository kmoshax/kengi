//! Takes a piece of sound apart into its pitches, and puts it together again (Stockham's order of the fast Fourier transform).
const std = @import("std");

pub const size = 1024;
const steps = std.math.log2_int(usize, size);

/// Complex numbers: all real parts, then all others.
pub const Spectrum = struct {
    real: [size]f32 align(32) = @splat(0),
    other: [size]f32 align(32) = @splat(0),
};

const turns = turns: {
    @setEvalBranchQuota(size * 100);
    var list: [size / 2][2]f32 = undefined;
    for (&list, 0..) |*turn, number| {
        const angle = -std.math.tau * @as(f64, number) / size;
        turn.* = .{ @floatCast(@cos(angle)), @floatCast(@sin(angle)) };
    }
    break :turns list;
};

pub fn takeApart(what: *Spectrum) void {
    var beside: Spectrum = undefined;
    var from = what;
    var to = &beside;
    for (0..steps) |step| {
        const stride = @as(usize, 1) << @intCast(step);
        const groups = size / 2 / stride;
        for (0..groups) |group| {
            const turn = turns[group * stride];
            const first = stride * group;
            const second = first + size / 2;
            butterfly(
                .{ from.real[first..][0..stride], from.other[first..][0..stride] },
                .{ from.real[second..][0..stride], from.other[second..][0..stride] },
                .{ to.real[2 * first ..][0..stride], to.other[2 * first ..][0..stride] },
                .{ to.real[2 * first + stride ..][0..stride], to.other[2 * first + stride ..][0..stride] },
                turn,
            );
        }
        std.mem.swap(*Spectrum, &from, &to);
    }
    if (from != what) what.* = from.*;
}

/// The same backwards, `size` times too loud.
pub fn putTogether(what: *Spectrum) void {
    for (&what.other) |*other| other.* = -other.*;
    takeApart(what);
    for (&what.other) |*other| other.* = -other.*;
}

fn butterfly(a: [2][]const f32, b: [2][]const f32, sum: [2][]f32, rest: [2][]f32, turn: [2]f32) void {
    for (a[0], a[1], b[0], b[1], sum[0], sum[1], rest[0], rest[1]) |a_real, a_other, b_real, b_other, *sum_real, *sum_other, *rest_real, *rest_other| {
        const real = a_real - b_real;
        const other = a_other - b_other;
        sum_real.* = a_real + b_real;
        sum_other.* = a_other + b_other;
        rest_real.* = real * turn[0] - other * turn[1];
        rest_other.* = real * turn[1] + other * turn[0];
    }
}

/// Adds `a` times `b`, pitch by pitch.
pub fn addProduct(sum: *Spectrum, a: *const Spectrum, b: *const Spectrum) void {
    const Wide = @Vector(8, f32);
    var number: usize = 0;
    while (number < size) : (number += 8) {
        const a_real: Wide = a.real[number..][0..8].*;
        const a_other: Wide = a.other[number..][0..8].*;
        const b_real: Wide = b.real[number..][0..8].*;
        const b_other: Wide = b.other[number..][0..8].*;
        sum.real[number..][0..8].* = @as(Wide, sum.real[number..][0..8].*) + a_real * b_real - a_other * b_other;
        sum.other[number..][0..8].* = @as(Wide, sum.other[number..][0..8].*) + a_real * b_other + a_other * b_real;
    }
}
