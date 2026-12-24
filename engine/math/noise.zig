const math = @import("math.zig");
const V3 = math.V3;

/// Smooth random hills from 0 to 1, always the same for the same point. One hill is about one unit wide.
pub fn noise(point: V3) f32 {
    const low = @floor(point);
    const f = point - low;
    const s = f * f * (math.splat(3) - math.splat(2) * f);
    const i: @Vector(3, i32) = @intFromFloat(low);
    var sum: f32 = 0;
    inline for (0..8) |k| {
        const o = [3]i32{ k & 1, k >> 1 & 1, k >> 2 };
        var h: u32 = @bitCast((i[0] + o[0]) *% 374761393 +% (i[1] + o[1]) *% 668265263 +% (i[2] + o[2]) *% 1274126177);
        h = (h ^ h >> 13) *% 1103515245;
        h ^= h >> 16;
        const w = (if (o[0] == 1) s[0] else 1 - s[0]) * (if (o[1] == 1) s[1] else 1 - s[1]) * (if (o[2] == 1) s[2] else 1 - s[2]);
        sum += w * @as(f32, @floatFromInt(h & 0xffffff)) / 0xffffff;
    }
    return sum;
}
