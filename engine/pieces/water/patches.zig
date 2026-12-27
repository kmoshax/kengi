//! Cuts the surface into patches that are small near the eye and large far away (Strugar, "Continuous Distance-Dependent Level of
//! Detail"). In the outer part of each the shader makes the quads twice as large, so that they fit to those of the next one.
const std = @import("std");
const math = @import("math");
const drawing = @import("drawing");
const layout = @import("water").layout;
const Look = @import("water").Look;
const Share = @import("water").Share;
const Patch = layout.Patch;
const V3 = math.V3;

pub const most = 1024;

const smallest = 1;
const largest = 65536;

pub const Patches = struct {
    out: []Patch,
    count: usize = 0,
    view: drawing.View,
    body: u32,
    share: *const Share,
    look: *const Look,
    clock: f64,
    /// Where the water ends along x and z.
    low: [2]f32,
    high: [2]f32,
    /// How far waves go up, down and aside.
    margin: f32,

    pub fn addAll(self: *Patches) void {
        for ([_]f32{ -largest, 0 }) |x| for ([_]f32{ -largest, 0 }) |z| self.add(.{ .corner = .{ x, z }, .side = largest, .body = self.body });
    }

    fn add(self: *Patches, patch: Patch) void {
        for (patch.corner, self.low, self.high) |from, low, high| if (from >= high or from + patch.side <= low) return;

        const half = patch.side * 0.5;
        var middle: V3 = .{ patch.corner[0] + half, 0, patch.corner[1] + half };
        middle[1] = self.share.levelOf(self.look, middle, self.clock);
        const radius = half * std.math.sqrt2;
        if (self.view.sees(middle, radius * (1 + self.share.spared.steep) + self.margin) == null) return;

        const is_far = self.distanceTo(patch, middle[1]) >= layout.patch_distance * patch.side;
        if (!is_far and patch.side > smallest) return self.addQuarters(patch);
        if (self.count == self.out.len) return;
        self.out[self.count] = patch;
        self.count += 1;
    }

    fn addQuarters(self: *Patches, patch: Patch) void {
        const half = patch.side * 0.5;
        for ([_]f32{ 0, half }) |x| for ([_]f32{ 0, half }) |z| {
            self.add(.{ .corner = .{ patch.corner[0] + x, patch.corner[1] + z }, .side = half, .body = patch.body });
        };
    }

    fn distanceTo(self: *const Patches, patch: Patch, level: f32) f32 {
        const low: V3 = .{ patch.corner[0], level, patch.corner[1] };
        const high = low + V3{ patch.side, 0, patch.side };
        const eye: V3 = self.view.frame.eye;
        return math.length(eye - @min(@max(eye, low), high));
    }
};
