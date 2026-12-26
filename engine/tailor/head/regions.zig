//! What skin is like in different places of a face, from the 68 marks of Multi-PIE.
const std = @import("std");
const vectors = @import("../vectors.zig");
const V2 = vectors.V2;
const V3 = vectors.V3;
const all = vectors.all;
const smooth = vectors.smooth;

/// Each from 0 to 1.
pub const Look = struct {
    lips: f64 = 0,
    blood: f64 = 0,
    dark: f64 = 0,
    oil: f64 = 0,

    /// As a file has it.
    pub fn steps(self: Look) [4]u8 {
        var out: [4]u8 = undefined;
        for (&out, [4]f64{ self.lips, self.blood, self.dark, self.oil }) |*step, value| step.* = @intFromFloat(@floor(value * 255 + 0.5));
        return out;
    }
};

pub const Marks = struct {
    /// In space, in metres.
    at: [68]V3,
    /// On the picture that covers the face.
    on: [68]V2,

    pub fn middleOfEars(self: *const Marks) V3 {
        return vectors.middle(&.{ self.at[right_ear], self.at[left_ear] });
    }

    fn middleOf(self: *const Marks, comptime marks: []const usize) V3 {
        var places: [marks.len]V3 = undefined;
        for (&places, marks) |*place, mark| place.* = self.at[mark];
        return vectors.middle(&places);
    }
};

const right_ear = 0;
const left_ear = 16;
const chin = 8;
const nose_bridge = 28;
const nose_tip = 30;
pub const outer_lips = [_]usize{ 48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 58, 59 };

/// The two halves of a face.
const halves = .{
    .{ .eye = &.{ 36, 37, 38, 39, 40, 41 }, .lower_lid = &.{ 39, 40, 41 }, .mouth = 48, .cheek_bone = 2, .nostril = 31, .ear = right_ear },
    .{ .eye = &.{ 42, 43, 44, 45, 46, 47 }, .lower_lid = &.{ 42, 47, 46 }, .mouth = 54, .cheek_bone = 14, .nostril = 35, .ear = left_ear },
};

/// What all points of a face are measured from.
pub const Regions = struct {
    marks: *const Marks,
    lips: [outer_lips.len * 6]V2,

    pub fn init(marks: *const Marks) Regions {
        return .{ .marks = marks, .lips = rounded(marks) };
    }

    pub fn lookAt(self: *const Regions, at: V3, on: V2) Look {
        const marks = self.marks;
        const near: Near = .{ .at = at };
        const forehead = vectors.middle(&.{ marks.at[21], marks.at[22] }) + V3{ 0, 0.035, 0 };

        var under_eye: f64 = 0;
        var nostril: f64 = 0;
        var cheek: f64 = 0;
        var ear: f64 = 0;
        var to_rim = std.math.inf(f64);
        inline for (halves) |half| {
            const middle_of_cheek = vectors.middle(&.{ marks.middleOf(half.eye), marks.at[half.mouth], marks.at[half.cheek_bone] });
            under_eye = @max(under_eye, near.to(marks.middleOf(half.lower_lid) - V3{ 0, 0.007, 0 }, 0.011));
            nostril = @max(nostril, near.to(marks.at[half.nostril], 0.008));
            cheek = @max(cheek, near.to(middle_of_cheek, 0.024));
            if (@abs(at[0]) > @abs(marks.at[half.ear][0])) ear = @max(ear, near.to(marks.at[half.ear], 0.045));
            to_rim = @min(to_rim, toLoop(marks, half.eye, at));
        }

        return .{
            .lips = smooth(-0.004, 0.005, inside(on, &self.lips)),
            .blood = @min(1, 0.75 * near.to(marks.at[nose_tip], 0.013) + 0.6 * nostril + 0.7 * cheek + 0.9 * ear +
                0.35 * near.to(marks.at[chin], 0.016) + 0.8 * smooth(0.0035, 0.0005, to_rim)),
            .dark = @min(1, 0.8 * under_eye + 0.5 * smooth(0.012, 0.002, to_rim)),
            .oil = @min(1, near.to(marks.at[nose_tip], 0.013) + 0.8 * near.to(marks.at[nose_bridge], 0.014) +
                0.75 * near.to(forehead, 0.035) + 0.35 * near.to(marks.at[chin], 0.015)),
        };
    }
};

const Near = struct {
    at: V3,

    /// 1 there, and less the farther away it is.
    fn to(self: Near, place: V3, size: f64) f64 {
        const far = vectors.distance(self.at, place) / size;
        return @exp(-(far * far));
    }
};

/// How far it is to the nearest place on the line through these marks and back.
fn toLoop(marks: *const Marks, comptime loop: []const usize, at: V3) f64 {
    var nearest = std.math.inf(f64);
    for (loop, 0..) |mark, i| {
        const from = marks.at[mark];
        const way = marks.at[loop[(i + 1) % loop.len]] - from;
        const part = std.math.clamp(vectors.dot(way, at - from) / vectors.dot(way, way), 0, 1);
        nearest = @min(nearest, vectors.distance(at, from + way * all(part)));
    }
    return nearest;
}

/// A soft line around the lips.
fn rounded(marks: *const Marks) [outer_lips.len * 6]V2 {
    const count = outer_lips.len;
    var line: [count * 6]V2 = undefined;
    for (&line, 0..) |*place, i| {
        const first = i / 6;
        var corners: [4]V2 = undefined;
        for (&corners, 0..) |*corner, k| corner.* = marks.on[outer_lips[(first + count + k - 1) % count]];
        place.* = vectors.curve(corners[0], corners[1], corners[2], corners[3], vectors.float(i % 6) / 6);
    }
    return line;
}

/// How far inside of the outline, or how far outside of it as a number below zero.
pub fn inside(at: V2, outline: []const V2) f64 {
    var nearest = std.math.inf(f64);
    var is_inside = false;
    for (outline, 0..) |a, i| {
        const b = outline[(i + 1) % outline.len];
        const way = b - a;
        const to = at - a;
        const part = std.math.clamp(@reduce(.Add, to * way) / @reduce(.Add, way * way), 0, 1);
        const away = to - way * @as(V2, @splat(part));
        nearest = @min(nearest, @sqrt(@reduce(.Add, away * away)));
        if ((a[1] > at[1]) != (b[1] > at[1]) and at[0] < way[0] * to[1] / way[1] + a[0]) is_inside = !is_inside;
    }
    return if (is_inside) nearest else -nearest;
}
