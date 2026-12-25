//! What can be seen of a block: which of its sides, and how the blocks around it shade them.
const Cells = @import("blocks").Cells;
const Face = @import("blocks").layout.Face;

pub const Place = @Vector(3, i32);
const units = [3]Place{ .{ 1, 0, 0 }, .{ 0, 1, 0 }, .{ 0, 0, 1 } };

/// In `Face.look`: no corner is in the shade.
const all_open = 0xff00;

/// First the side toward +x, then -x, and so on for y and z.
pub const side_count = 6;

/// Drawn after everything else. A lamp is glass that shines, and is drawn like a solid block.
pub fn isClear(cells: Cells, kind: u8) bool {
    return cells.kinds[kind].clear() and cells.kinds[kind].glow == 0;
}

/// Nothing when this side cannot be seen.
pub fn faceOf(cells: Cells, place: Place, kind: u8, side: usize) ?Face {
    const axis = side / 2;
    const front = if (side % 2 == 0) place + units[axis] else place - units[axis];
    if (isHidden(cells, front, kind)) return null;

    const shade: u32 = if (isClear(cells, kind)) all_open else shadeOf(cells, place, front, axis);
    return .{ .place = packPlace(place, side), .look = kind | shade };
}

/// One of the four large pieces of water around the world, which begins at height `y`.
pub fn seaFace(piece: usize, y: i32, kind: u8) Face {
    return .{ .place = packPlace(.{ @intCast(piece), y, 0 }, Face.sea), .look = @as(u32, kind) | all_open };
}

fn packPlace(place: Place, side: usize) u32 {
    const x, const y, const z = @as([3]u32, @as(@Vector(3, u32), @intCast(place)));
    return x | y << 8 | z << 16 | @as(u32, @intCast(side)) << 24;
}

fn isHidden(cells: Cells, front: Place, kind: u8) bool {
    const x, const y, const z = front;
    if (!cells.holds(x, y, z)) {
        // Nobody looks at the world from below or from beyond its edge.
        const is_above = y >= cells.size[1];
        return !is_above;
    }
    const neighbour = cells.get(x, y, z);
    return neighbour != 0 and (neighbour == kind or !cells.kinds[neighbour].clear());
}

/// How much of the sky each corner sees past its neighbours, and which edges stick out.
fn shadeOf(cells: Cells, place: Place, front: Place, axis: usize) u32 {
    const across = units[(axis + 1) % 3];
    const along = units[(axis + 2) % 3];
    var out: u32 = 0;

    for (0..4) |corner| {
        const first = if (corner & 1 == 1) across else -across;
        const second = if (corner & 2 == 2) along else -along;
        const walls = blocksView(cells, front + first) + blocksView(cells, front + second);
        const open = if (walls == 2) 0 else 3 - walls - blocksView(cells, front + first + second);
        out |= open << @intCast(8 + 2 * corner);
    }
    for ([4]Place{ -across, across, -along, along }, 0..) |beside, edge| {
        const sticks_out = blocksView(cells, place + beside) + blocksView(cells, front + beside) == 0;
        if (sticks_out) out |= @as(u32, 1) << @intCast(16 + edge);
    }
    return out;
}

/// 1 when nothing can be seen through the block there.
fn blocksView(cells: Cells, place: Place) u32 {
    const x, const y, const z = place;
    const kind = cells.get(x, y, z);
    return @intFromBool(kind != 0 and !cells.kinds[kind].clear());
}
