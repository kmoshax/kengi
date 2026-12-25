const std = @import("std");
const shaders = @import("shaders");
const vk = @import("vulkan");
const drawing = @import("drawing");
const Grid = drawing.Grid;
const Plan = drawing.Plan;

/// Bounced light. Probes stand all over the level, and in each picture some of them measure it again.
pub const Light = struct {
    pipelines: Pipelines = .{},
    probes: vk.Buffer(shaders.Probe),
    grid: Grid = .{},
    /// How many were measured since the level began.
    measured: u32 = 0,

    const Pipelines = drawing.Pipelines("probes", .{ .measure = drawing.Computing{ .shader = "updateProbes" } });

    pub fn init(gpu: *vk.Gpu) !Light {
        return .{ .probes = try .init(gpu, drawing.max_probes, .gpu) };
    }

    pub fn free(self: Light, gpu: *vk.Gpu) void {
        self.pipelines.free(gpu);
        self.probes.free(gpu);
    }

    /// Starts over when the level is another one.
    fn moveTo(self: *Light, gpu: *vk.Gpu, grid: Grid) void {
        if (grid.level == self.grid.level) return;
        gpu.waitUntilIdle();
        self.grid = grid;
        self.measured = 0;
        @memset(std.mem.sliceAsBytes(self.probes.items), 0);
    }

    /// Chooses the probes to measure in this picture.
    pub fn describe(self: *Light, gpu: *vk.Gpu, frame: *shaders.Frame, plan: Plan) void {
        self.moveTo(gpu, plan.grid);
        const total = self.grid.total();
        const amount = plan.amount(self.measured / total);

        frame.probes = self.probes.address;
        frame.grid = self.grid.count;
        frame.spacing = self.grid.spacing;
        frame.corner = self.grid.corner;
        frame.window = plan.window;
        frame.first = self.measured % total;
        frame.updates = amount;
        frame.fresh = plan.fresh;
        frame.guess_below = plan.guess_below;
        frame.guess_above = plan.guess_above;
        self.measured +%= @min(amount, total);
    }
};
