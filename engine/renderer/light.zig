const std = @import("std");
const shaders = @import("shaders");
const vk = @import("vulkan");
const grids = @import("grid.zig");
const pipelines = @import("pipelines.zig");
const Grid = grids.Grid;

/// Bounced light. Probes stand all over the level, and in each picture some of them measure it again.
pub const Light = struct {
    pipelines: Pipelines,
    probes: vk.Buffer(shaders.Probe),
    grid: Grid = .{},
    /// How many were measured since the level began.
    measured: u32 = 0,

    const Pipelines = pipelines.Pipelines("probes", .{ .measure = pipelines.Computing{ .shader = "updateProbes" } });

    pub const World = enum { boxes, map, blocks };

    pub fn init(workshop: *const pipelines.Workshop) !Light {
        return .{ .pipelines = try .init(workshop), .probes = try .init(workshop.gpu, grids.max_probes, .gpu) };
    }

    pub fn free(self: Light, gpu: *vk.Gpu) void {
        self.pipelines.free(gpu);
        self.probes.free(gpu);
    }

    /// Starts over when the level is another one.
    pub fn moveTo(self: *Light, gpu: *vk.Gpu, grid: Grid) void {
        if (grid.level == self.grid.level) return;
        gpu.waitUntilIdle();
        self.grid = grid;
        self.measured = 0;
        @memset(std.mem.sliceAsBytes(self.probes.items), 0);
    }

    /// Chooses the probes to measure in this picture. `just_changed` says that something was dug or built.
    pub fn describe(self: *Light, frame: *shaders.Frame, world: World, just_changed: bool, strong: bool) void {
        const total = self.grid.total();
        const amount = self.amountNow(world, just_changed, strong);
        frame.probes = self.probes.address;
        frame.grid = self.grid.count;
        frame.spacing = self.grid.spacing;
        frame.corner = self.grid.corner;
        frame.first = self.measured % total;
        frame.updates = amount;
        // What the probes knew is then worth less.
        if (just_changed) frame.fresh = 0.2;
        self.measured +%= @min(amount, total);
    }

    /// Many at once for a new level, then a part of the probes in each picture.
    fn amountNow(self: *const Light, world: World, just_changed: bool, strong: bool) u32 {
        const rounds = self.measured / self.grid.total();
        if (world == .blocks) {
            if (!strong) return if (just_changed) 128 else 64;
            if (rounds < 4) return 3072;
            return if (just_changed) 2048 else 1024;
        }

        if (rounds < 2) return if (strong) 4096 else 1024;
        const usual: u32 = if (world == .boxes) 2048 else if (strong) 192 else 48;
        // Later on only players move, and they change little.
        const is_settled = strong and rounds >= 12;
        return if (is_settled) usual / 2 else usual;
    }
};
