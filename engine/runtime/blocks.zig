//! What game code can do with a world of blocks.
const math = @import("math");
const physics = @import("physics");
const V3 = math.V3;

pub const BlockHit = extern struct { distance: f32 = 0, place: [3]f32 = @splat(0), before: [3]f32 = @splat(0) };

pub fn blockAt(comptime Kinds: type, position: V3) Kinds {
    const x, const y, const z = physics.cells.place(position);
    return @fromBackingInt(@intCast(physics.cells.get(x, y, z)));
}

pub fn rayBlock(from: V3, direction: V3, reach: f32) ?BlockHit {
    const hit = physics.cells.ray(from, direction, reach) orelse return null;
    return .{ .distance = hit.far, .place = physics.cells.middle(hit.at), .before = physics.cells.middle(hit.before) };
}

/// The column being filled. Several are filled at the same time.
pub threadlocal var column: []u8 = &.{};

/// Fills from height `from` up to `to`, over what was there.
pub fn layer(from: f32, to: f32, kind: anytype) void {
    const top: f32 = @floatFromInt(column.len);
    const first: usize = @intFromFloat(math.clamp(@round(from), 0, top));
    const end: usize = @intFromFloat(math.clamp(@round(to), 0, top));
    if (end > first) @memset(column[first..end], @backingInt(kind));
}
