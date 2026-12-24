//! What game code can do with a world of blocks.
const math = @import("shared").math;
const Cells = @import("shared").Cells;
const V3 = math.V3;

/// The world of blocks, if the game has one.
pub var cells: Cells = .{};

pub const BlockHit = extern struct { distance: f32 = 0, place: [3]f32 = @splat(0), before: [3]f32 = @splat(0) };
pub fn blockAt(comptime Kinds: type, position: V3) Kinds {
    const at = cells.place(position);
    return @fromBackingInt(@intCast(cells.get(at[0], at[1], at[2])));
}
pub fn rayBlock(from: V3, direction: V3, reach: f32) ?BlockHit {
    const hit = cells.ray(from, direction, reach) orelse return null;
    return .{ .distance = hit.far, .place = cells.middle(hit.at), .before = cells.middle(hit.before) };
}
/// The column being filled. Several are filled at the same time.
pub threadlocal var column: []u8 = &.{};
/// Fills from height `from` up to `to`, over what was there.
pub fn layer(from: f32, to: f32, kind: anytype) void {
    const top: f32 = @floatFromInt(column.len);
    const a: usize = @intFromFloat(math.clamp(@round(from), 0, top));
    const b: usize = @intFromFloat(math.clamp(@round(to), 0, top));
    if (b > a) @memset(column[a..b], @backingInt(kind));
}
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
