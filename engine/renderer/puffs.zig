//! In which order smoke and dust are drawn.
const std = @import("std");
const hot = @import("hot");
const math = @import("math");
const Puff = @import("shaders").Puff;
const V3 = math.V3;

/// The farthest is drawn first, because the others let it shine through.
pub const farthestFirst = hot.function("puffs.farthestFirst", farthestFirstNow);

fn farthestFirstNow(puffs: []Puff, eye: V3) void {
    std.mem.sort(Puff, puffs, eye, isFarther);
}

fn isFarther(eye: V3, a: Puff, b: Puff) bool {
    return math.length(@as(V3, a.begin) - eye) > math.length(@as(V3, b.begin) - eye);
}
