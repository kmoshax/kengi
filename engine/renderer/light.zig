const std = @import("std");
const shaders = @import("shaders");
const vk = @import("vulkan");
const drawing = @import("drawing");
const Grid = drawing.Grid;
const Plan = drawing.Plan;

/// Bounced light. Probes stand all over the level, and in each picture some of them measure it again. One more stands nowhere and sees
/// nothing but sky and ground. It stands for open land that is too far away for probes.
pub const Light = struct {
    pipelines: Pipelines = .{},
    probes: vk.Buffer(shaders.Probe),
    grid: Grid = .{},
    /// How many were measured since the level began.
    measured: u32 = 0,

    const Pipelines = drawing.Pipelines("probes", .{
        .open = drawing.Computing{ .shader = "lookAtSky" },
        .measure = drawing.Computing{ .shader = "updateProbes" },
    });

    pub fn init(gpu: *vk.Gpu) !Light {
        return .{ .probes = try unmeasured(gpu) };
    }

    pub fn free(self: Light, gpu: *vk.Gpu) void {
        self.pipelines.free(gpu);
        self.probes.free(gpu);
    }

    /// Starts over when the level is another one.
    fn moveTo(self: *Light, gpu: *vk.Gpu, grid: Grid) !void {
        if (grid.level == self.grid.level) return;
        const probes = try unmeasured(gpu);
        self.probes.free(gpu);
        self.probes = probes;
        self.grid = grid;
        self.measured = 0;
    }

    fn unmeasured(gpu: *vk.Gpu) !vk.Buffer(shaders.Probe) {
        const probes: vk.Buffer(shaders.Probe) = try .init(gpu, drawing.max_probes + 1, .gpu);
        @memset(std.mem.sliceAsBytes(probes.items), 0);
        return probes;
    }

    /// Chooses the probes to measure in this picture.
    pub fn describe(self: *Light, gpu: *vk.Gpu, frame: *shaders.Frame, plan: Plan) !void {
        try self.moveTo(gpu, plan.grid);
        const total = self.grid.total();
        const amount = plan.amount(self.measured / total);

        frame.probes = self.probes.address;
        frame.open = self.probes.address.plus(drawing.max_probes);
        frame.grid = self.grid.count;
        frame.spacing = self.grid.spacing;
        frame.corner = self.grid.corner;
        frame.window = plan.window;
        frame.first = self.measured % total;
        frame.updates = amount;
        frame.fresh = plan.fresh;
        frame.border = plan.border;
        self.measured +%= @min(amount, total);
    }

    /// Measures light for the picture that was described.
    pub fn compute(self: *const Light, commands: vk.c.VkCommandBuffer, updates: u32) void {
        const together = 16;
        vk.compute(commands, self.pipelines.get(.open), 1, 1);
        vk.compute(commands, self.pipelines.get(.measure), (updates + together - 1) / together, 1);
    }
};
