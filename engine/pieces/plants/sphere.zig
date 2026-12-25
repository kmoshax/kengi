//! Directions all around, evenly apart, and the triangles between them. A coarse sphere has the first corners of a finer one.
const math = @import("math");
const V3 = math.V3;

pub const levels = 3;
pub const corners = [levels]u32{ 12, 42, 162 };

pub const directions: [corners[levels - 1]]V3 = made.directions;

/// Three corners for each triangle, from the coarsest to the finest.
pub fn triangles(comptime level: usize) *const [faces(level)][3]u32 {
    return made.triangles[level][0..comptime faces(level)];
}

fn faces(level: usize) usize {
    return @as(usize, 20) << @intCast(2 * level);
}

const Made = struct {
    directions: [corners[levels - 1]]V3,
    triangles: [levels][faces(levels - 1)][3]u32,
};

const made: Made = make: {
    @setEvalBranchQuota(1_000_000);
    var all: Made = .{ .directions = undefined, .triangles = undefined };
    var count: u32 = 0;

    // The corners of three golden rectangles that stand in each other.
    const golden = 1.6180339887;
    for (0..3) |axis| for ([_]f32{ -1, 1 }) |low| for ([_]f32{ -golden, golden }) |high| {
        var place: [3]f32 = @splat(0);
        place[axis] = low;
        place[(axis + 1) % 3] = high;
        all.directions[count] = math.normalize(@as(V3, place));
        count += 1;
    };

    var found = 0;
    for (0..12) |a| for (a + 1..12) |b| for (b + 1..12) |c| {
        const one = all.directions[a];
        const two = all.directions[b];
        const three = all.directions[c];
        const nearest = 0.4;
        if (math.dot(one, two) < nearest or math.dot(two, three) < nearest or math.dot(three, one) < nearest) continue;
        const is_outward = math.dot(math.cross(two - one, three - one), one) > 0;
        all.triangles[0][found] = if (is_outward) .{ a, b, c } else .{ a, c, b };
        found += 1;
    };

    for (1..levels) |level| {
        const first = count;
        for (all.triangles[level - 1][0..faces(level - 1)], 0..) |corner, number| {
            var between: [3]u32 = undefined;
            for (&between, 0..) |*middle, i| {
                const way = math.normalize(all.directions[corner[i]] + all.directions[corner[(i + 1) % 3]]);
                middle.* = for (all.directions[first..count], first..) |known, place| {
                    if (math.dot(known, way) > 0.9999) break place;
                } else new: {
                    all.directions[count] = way;
                    count += 1;
                    break :new count - 1;
                };
            }
            all.triangles[level][number * 4 ..][0..4].* = .{
                .{ corner[0], between[0], between[2] },
                .{ between[0], corner[1], between[1] },
                .{ between[2], between[1], corner[2] },
                between,
            };
        }
    }
    break :make all;
};
