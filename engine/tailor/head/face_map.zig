//! A picture that lies over a face like all its pictures and says, for each place, how thick a beard grows there (red) and how deep age
//! folds the skin (green). It is drawn between the marks of the face, so it fits every head that has them.
const std = @import("std");
const hot = @import("hot");
const regions = @import("regions.zig");
const together = @import("../together.zig");
const vectors = @import("../vectors.zig");
const Marks = regions.Marks;
const V2 = vectors.V2;
const float = vectors.float;
const smooth = vectors.smooth;

pub const size = 512;
pub const Pixel = [3]u8;

pub const draw = hot.function("tailor.face_map.draw", drawNow);

fn drawNow(marks: *const Marks, pixels: []Pixel, helpers: together.Together) void {
    const drawing: Drawing = .init(.init(marks), pixels);
    together.each(helpers, size, &drawing, Drawing.row);
}

const Drawing = struct {
    face: Face,
    beard: [beard_line.len]V2,
    lips: [regions.outer_lips.len]V2,
    folds: [folds.len]Fold,
    pixels: []Pixel,

    fn init(face: Face, pixels: []Pixel) Drawing {
        var self: Drawing = .{ .face = face, .beard = undefined, .lips = undefined, .folds = undefined, .pixels = pixels };
        for (&self.beard, beard_line) |*place, spot| place.* = face.at(spot);
        for (&self.lips, regions.outer_lips) |*place, mark| place.* = face.marks.on[mark];
        for (&self.folds, folds) |*fold, described| fold.* = .init(face, described);
        return self;
    }

    fn row(self: *const Drawing, y: usize) void {
        for (self.pixels[y * size ..][0..size], 0..) |*pixel, x| {
            const at: V2 = .{ (float(x) + 0.5) / size, (float(y) + 0.5) / size };
            var deep: f64 = 0;
            for (&self.folds) |*fold| deep = @max(deep, fold.depthAt(at));
            pixel.* = .{ inSteps(self.beardAt(at)), inSteps(deep), 0 };
        }
    }

    fn beardAt(self: *const Drawing, at: V2) f64 {
        const wide = self.face.wide;
        return smooth(-0.015 * wide, 0.035 * wide, regions.inside(at, &self.beard)) *
            smooth(-0.004 * wide, -0.022 * wide, regions.inside(at, &self.lips));
    }

    fn inSteps(share: f64) u8 {
        return @intFromFloat(@floor(share * 255 + 0.5));
    }
};

/// How a face lies on its picture.
const Face = struct {
    marks: *const Marks,
    wide: f64,
    across: V2,
    up: V2,

    fn init(marks: *const Marks) Face {
        const ears = marks.on[16] - marks.on[0];
        const nose = marks.on[27] - marks.on[30];
        const wide = length(ears);
        return .{ .marks = marks, .wide = wide, .across = ears * same(1 / wide), .up = nose * same(1 / length(nose)) };
    }

    fn at(self: Face, spot: Spot) V2 {
        return self.marks.on[spot.mark] + (self.across * same(spot.aside * self.wide) + self.up * same(spot.above * self.wide));
    }
};

/// So much of the width of the face to its side and up from a mark.
const Spot = struct {
    mark: usize,
    aside: f64,
    above: f64,

    fn of(mark: usize, aside: f64, above: f64) Spot {
        return .{ .mark = mark, .aside = aside, .above = above };
    }
};

/// Along the jaw from ear to ear, back over the cheeks, and up to the nose.
const beard_line = [_]Spot{
    .of(1, 0, 0.05),       .of(2, -0.06, 0),     .of(4, -0.08, -0.08),
    .of(6, -0.05, -0.16),  .of(8, 0, -0.2),      .of(10, 0.05, -0.16),
    .of(12, 0.08, -0.08),  .of(14, 0.06, 0),     .of(15, 0, 0.05),
    .of(14, -0.07, 0.02),  .of(13, -0.12, 0.05), .of(54, 0.09, 0.05),
    .of(35, 0.035, -0.02), .of(33, 0, -0.015),   .of(31, -0.035, -0.02),
    .of(48, -0.09, 0.05),  .of(3, 0.12, 0.05),   .of(2, 0.07, 0.02),
};

/// A line in the skin: through which places, how wide it is, and how deep in its middle.
const Described = struct { line: []const Spot, wide: f64, deep: f64 };

const folds = forehead ++ besideNose(-1, 31, 48, 36, 39, 41, 21) ++ besideNose(1, 35, 54, 45, 42, 46, 22);

const forehead = [_]Described{ acrossForehead(0.1, 0.6), acrossForehead(0.165, 0.48), acrossForehead(0.23, 0.36) };

fn acrossForehead(comptime above: f64, comptime deep: f64) Described {
    return .{ .wide = 0.012, .deep = deep, .line = &.{
        .of(18, 0, above - 0.02), .of(20, 0, above + 0.01), .of(27, 0, above + 0.065), .of(23, 0, above + 0.015), .of(25, 0, above - 0.02),
    } };
}

fn besideNose(
    comptime side: f64,
    comptime nose: usize,
    comptime mouth: usize,
    comptime eye: usize,
    comptime inner: usize,
    comptime low: usize,
    comptime brow: usize,
) [7]Described {
    return .{
        // From the nose around the mouth, and from its corner down.
        .{ .wide = 0.02, .deep = 1, .line = &.{
            .of(nose, side * 0.03, 0.03),
            .of(nose, side * 0.075, -0.03),
            .of(mouth, side * 0.06, 0.03),
            .of(mouth, side * 0.06, -0.04),
        } },
        .{ .wide = 0.014, .deep = 0.55, .line = &.{
            .of(mouth, side * 0.015, -0.01), .of(mouth, side * 0.03, -0.06), .of(mouth, side * 0.03, -0.1),
        } },
        // Beside and under the eye, and between the brows.
        besideEye(side, eye, 0.05),
        besideEye(side, eye, 0.005),
        besideEye(side, eye, -0.04),
        .{ .wide = 0.014, .deep = 0.65, .line = &.{ .of(inner, 0, -0.03), .of(low, 0, -0.055), .of(eye, side * -0.01, -0.045) } },
        .{ .wide = 0.01, .deep = 0.6, .line = &.{ .of(brow, side * 0.01, 0.045), .of(brow, 0, 0), .of(brow, side * 0.005, -0.03) } },
    };
}

fn besideEye(comptime side: f64, comptime eye: usize, comptime above: f64) Described {
    return .{ .wide = 0.008, .deep = 0.6, .line = &.{
        .of(eye, side * 0.035, above * 0.4), .of(eye, side * 0.075, above * 0.9), .of(eye, side * 0.115, above * 1.6),
    } };
}

const Fold = struct {
    line: [most_corners]V2,
    corners: usize,
    wide: f64,
    deep: f64,

    const steps = 8;
    const most_corners = 4 * steps + 1;

    /// Softly through all places.
    fn init(face: Face, described: Described) Fold {
        const spots = described.line;
        var self: Fold = .{ .line = undefined, .corners = (spots.len - 1) * steps + 1, .wide = described.wide * face.wide, .deep = described.deep };
        for (self.line[0..self.corners], 0..) |*place, i| {
            const first = @min(i / steps, spots.len - 2);
            place.* = vectors.curve(
                face.at(spots[first -| 1]),
                face.at(spots[first]),
                face.at(spots[first + 1]),
                face.at(spots[@min(first + 2, spots.len - 1)]),
                float(i) / steps - float(first),
            );
        }
        return self;
    }

    fn depthAt(self: *const Fold, at: V2) f64 {
        var nearest = std.math.inf(f64);
        var part: f64 = 0;
        for (self.line[0 .. self.corners - 1], self.line[1..self.corners], 0..) |a, b, i| {
            const way = b - a;
            const along = std.math.clamp(dot(at - a, way) / @max(dot(way, way), 1e-12), 0, 1);
            const far = length(at - (a + way * same(along)));
            if (far >= nearest) continue;
            nearest = far;
            part = (float(i) + along) / float(self.corners - 1);
        }
        const ends = smooth(0, 0.25, part) * smooth(1, 0.75, part);
        const away = nearest / self.wide;
        return self.deep * ends * @exp(-(away * away) * 2);
    }
};

fn same(value: f64) V2 {
    return @splat(value);
}

fn dot(a: V2, b: V2) f64 {
    return @reduce(.Add, a * b);
}

fn length(way: V2) f64 {
    return @sqrt(dot(way, way));
}
