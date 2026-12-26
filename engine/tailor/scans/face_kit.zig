//! How to read ICT-FaceKit (MIT, USC Institute for Creative Technologies): a head at rest, one more for each shape that a face can take, and
//! one for each way in which people differ. The numbers are those of its README.
const std = @import("std");
const vectors = @import("../vectors.zig");
const Point = vectors.Point;
const V3 = vectors.V3;
const Tissue = @import("people").layout.Toon.Tissue;

pub const folder = "FaceXModel";
pub const resting = "generic_neutral_mesh.obj";
/// So many of its units are one metre.
pub const metre = 100;

/// It holds a hundred, and the first ones are where people differ most.
pub const most_people = 24;
pub fn personFile(buffer: []u8, number: usize) []const u8 {
    return std.fmt.bufPrint(buffer, "identity{d:0>3}.obj", .{number}) catch unreachable;
}

/// `mouthSmile_L.obj` is `mouthSmileLeft`, as ARKit calls it. Nothing for a file that is no shape of a face.
pub fn shapeName(gpa: std.mem.Allocator, file: []const u8) !?[]const u8 {
    if (!std.mem.endsWith(u8, file, ".obj")) return null;
    for ([_][]const u8{ "generic", "identity", "Pupil" }) |other| if (std.mem.startsWith(u8, file, other)) return null;

    const name = file[0 .. file.len - ".obj".len];
    for ([_][]const u8{ "_L", "_R" }, [_][]const u8{ "Left", "Right" }) |short, side| {
        if (std.mem.endsWith(u8, name, short)) return try std.mem.concat(gpa, u8, &.{ name[0 .. name.len - short.len], side });
    }
    return try gpa.dupe(u8, name);
}

/// How much of a shape a face has already while nothing happens in it. Heads are scanned with their eyes wide open. The upper lid then
/// hangs 3.7 mm above the middle of the pupil, and the lower one 5.3 below, as in most people (3.5 and 5.2).
pub fn relaxed(shape: []const u8) f64 {
    if (std.mem.startsWith(u8, shape, "eyeBlink")) return 0.04;
    if (std.mem.startsWith(u8, shape, "eyeSquint")) return 0.45;
    return 0;
}

pub const Span = struct { first: u32, last: u32 };

/// Its polygons by what they are made of.
pub const parts = [_]struct { tissue: Tissue, polygons: Span }{
    .{ .tissue = .skin, .polygons = .{ .first = 0, .last = 11143 } },
    .{ .tissue = .gums, .polygons = .{ .first = 11144, .last = 13225 } },
    .{ .tissue = .skin, .polygons = .{ .first = 13226, .last = 14033 } },
    .{ .tissue = .gums, .polygons = .{ .first = 14034, .last = 17005 } },
    .{ .tissue = .teeth, .polygons = .{ .first = 17006, .last = 21495 } },
    .{ .tissue = .eye, .polygons = .{ .first = 21496, .last = 22295 } },
    .{ .tissue = .eye, .polygons = .{ .first = 23094, .last = 23893 } },
    .{ .tissue = .tears, .polygons = .{ .first = 24692, .last = 25017 } },
    .{ .tissue = .lids, .polygons = .{ .first = 25048, .last = 25303 } },
};
/// Polygons that show where lashes go, from the lid to the tip.
pub const lashes: Span = .{ .first = 25304, .last = 26383 };

pub fn isSkin(polygon: usize) bool {
    for (parts) |part| if (part.tissue == .skin and polygon >= part.polygons.first and polygon <= part.polygons.last) return true;
    return false;
}

/// The points of each eyeball, the left one first.
pub const eyes = [2]Span{ .{ .first = 21451, .last = 22220 }, .{ .first = 23021, .last = 23790 } };

pub fn eyeOf(point: u32) ?usize {
    for (eyes, 0..) |span, side| if (point >= span.first and point <= span.last) return side;
    return null;
}

/// The cornea stands out in front, so only the other sides say where the middle of an eyeball is.
pub fn middleOfEye(points: []const Point, eye: Span) V3 {
    var low = vectors.all(std.math.inf(f64));
    var high = -low;
    for (points[eye.first .. eye.last + 1]) |point| {
        low = @min(low, vectors.from(point));
        high = @max(high, vectors.from(point));
    }
    return .{ (low[0] + high[0]) / 2, (low[1] + high[1]) / 2, low[2] + (high[0] - low[0]) / 2 };
}

/// The 68 marks of Multi-PIE.
pub const landmarks = [68]u32{
    1225, 1888, 1052, 367,  1719, 1722, 2199, 1447, 966,  3661, 4390, 3927, 3924, 2608, 3272, 4088, 3443, 268,  493,  1914, 2044, 1401, 3615,
    4240, 4114, 2734, 2509, 978,  4527, 4942, 4857, 1140, 2075, 1147, 4269, 3360, 1507, 1542, 1537, 1528, 1518, 1511, 3742, 3751, 3756, 3721,
    3725, 3732, 5708, 5695, 2081, 0,    4275, 6200, 6213, 6346, 6461, 5518, 5957, 5841, 5702, 5711, 5533, 6216, 6207, 6470, 5517, 5966,
};
