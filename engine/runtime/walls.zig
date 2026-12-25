//! What stops movement and rays in the running game.
const math = @import("math");
const physics = @import("physics");
const Boxes = @import("boxes.zig").Boxes;
const Cells = @import("blocks").Cells;
const Solids = @import("scene").Solids;
const V3 = math.V3;

pub var boxes: Boxes = .{};
pub var solids: Solids = .{};
pub var cells: Cells = .{};

pub fn slide(position: V3, velocity: V3, size: V3, step_up: f32, dt: f32) physics.Moved {
    return physics.slide(all(), position, velocity, size, step_up, dt);
}

/// Distance to the first wall, or `reach` when nothing is in the way.
pub fn rayLevel(from: V3, direction: V3, reach: f32) f32 {
    return physics.ray(all(), from, direction, reach);
}

fn all() struct { boxes: Boxes, solids: Solids, cells: Cells } {
    return .{ .boxes = boxes, .solids = solids, .cells = cells };
}
