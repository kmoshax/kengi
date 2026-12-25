//! Where the second thing of a painted picture lies, such as the timber of a wall that is plaster otherwise.
const std = @import("std");
const Picture = @import("images").Picture;
const Second = @import("about.zig").Second;
const Field = @import("field.zig").Field;

const V3 = @Vector(3, f32);

/// 1 where it lies, 0 where the first one does, and an edge between them that is about two pixels wide.
pub fn sharesOf(gpa: std.mem.Allocator, color: Picture, second: Second) !Field {
    const field: Field = try .init(gpa, color.width, color.height);
    errdefer field.free(gpa);
    switch (second.where) {
        .below => |share| markBelow(field, share),
        .like => |like| {
            try markLike(gpa, field, color, like);
            // A dark spot in the plaster is no timber, and a bright one in the timber no plaster.
            const small = field.values.len / 300;
            try field.withoutIslands(gpa, 1, small);
            try field.withoutIslands(gpa, 0, small);
        },
    }
    try field.blur(gpa, 0.8);
    return field;
}

fn markBelow(field: Field, share: f32) void {
    const high: f32 = @floatFromInt(field.height);
    for (0..field.height) |y| {
        const is_below = (@as(f32, @floatFromInt(y)) + 0.5) / high > 1 - share;
        @memset(field.row(y), if (is_below) 1 else 0);
    }
}

/// Divides all colours into two groups, of which the second begins at `like` and the first at whatever differs most from it (two
/// steps in turns: MacQueen 1967, "k-means").
fn markLike(gpa: std.mem.Allocator, field: Field, color: Picture, like: [3]u8) !void {
    // Grain and light around edges would make a group of their own.
    const grain = @as(f32, @floatFromInt(color.width)) / 256;
    var parts: [3]Field = undefined;
    var count: usize = 0;
    defer for (parts[0..count]) |part| part.free(gpa);
    for (&parts, 0..) |*part, which| {
        part.* = try .init(gpa, color.width, color.height);
        count += 1;
        for (part.values, color.pixels) |*value, pixel| value.* = @as(f32, @floatFromInt(pixel[which])) / 255;
        try part.blur(gpa, grain);
    }

    var second = V3{ @floatFromInt(like[0]), @floatFromInt(like[1]), @floatFromInt(like[2]) } / @as(V3, @splat(255));
    var first = middleOfUnlike(&parts, second);
    for (0..12) |_| {
        var sums: [2]V3 = @splat(@splat(0));
        var counts: [2]f32 = @splat(0);
        for (0..field.values.len) |i| {
            const here = colorAt(&parts, i);
            const group = @intFromBool(distance(here, second) < distance(here, first));
            sums[group] += here;
            counts[group] += 1;
        }
        if (counts[0] == 0 or counts[1] == 0) break;
        first = sums[0] / @as(V3, @splat(counts[0]));
        second = sums[1] / @as(V3, @splat(counts[1]));
    }

    const way = second - first;
    const length = @max(@reduce(.Add, way * way), 1e-6);
    for (field.values, 0..) |*value, i| value.* = std.math.clamp(@reduce(.Add, (colorAt(&parts, i) - first) * way) / length, 0, 1);
    try field.blur(gpa, 1.5 * grain);
    for (field.values) |*value| value.* = if (value.* > 0.5) 1 else 0;
}

fn colorAt(parts: *const [3]Field, i: usize) V3 {
    return .{ parts[0].values[i], parts[1].values[i], parts[2].values[i] };
}

fn distance(a: V3, b: V3) f32 {
    return @reduce(.Add, (a - b) * (a - b));
}

/// Of all that differs more from `like` than the average does.
fn middleOfUnlike(parts: *const [3]Field, like: V3) V3 {
    const pixels = parts[0].values.len;
    var usual: f32 = 0;
    for (0..pixels) |i| usual += distance(colorAt(parts, i), like) / @as(f32, @floatFromInt(pixels));

    var sum: V3 = @splat(0);
    var count: f32 = 0;
    for (0..pixels) |i| {
        const here = colorAt(parts, i);
        if (distance(here, like) < usual) continue;
        sum += here;
        count += 1;
    }
    return sum / @as(V3, @splat(@max(count, 1)));
}
