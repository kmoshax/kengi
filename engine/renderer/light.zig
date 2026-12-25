const std = @import("std");
const shaders = @import("shaders");
const vk = @import("vulkan");
const grids = @import("grid.zig");
const pipelines = @import("pipelines.zig");
const Grid = grids.Grid;

/// How light is measured in one world: where the probes stand, and how many of them measure in each picture.
pub const Plan = struct {
    grid: Grid,
    /// The first probe in each direction, where they move along with the eye.
    window: [3]i32 = @splat(0),
    /// Many at once for a new world, until every probe had so many turns.
    at_first: u32,
    first_rounds: u32 = 2,
    usual: u32,
    /// Later on, when only what moves still changes the light.
    settled: u32,
    /// How much of the light a probe finds replaces what it knew.
    fresh: f32 = 0.04,
    /// The light where no probe stands, from below and from above.
    guess_below: [3]f32 = .{ 0.05, 0.045, 0.04 },
    guess_above: [3]f32 = .{ 0.16, 0.18, 0.21 },

    pub fn still(grid: Grid, usual: u32, strong: bool) Plan {
        return .{
            .grid = grid,
            .at_first = if (strong) 4096 else 1024,
            .usual = usual,
            .settled = if (strong) usual / 2 else usual,
        };
    }

    fn amount(self: Plan, rounds: u32) u32 {
        const settled_rounds = 12;
        if (rounds < self.first_rounds) return self.at_first;
        return if (rounds < settled_rounds) self.usual else self.settled;
    }
};

/// Bounced light. Probes stand all over the level, and in each picture some of them measure it again.
pub const Light = struct {
    pipelines: Pipelines,
    probes: vk.Buffer(shaders.Probe),
    grid: Grid = .{},
    /// How many were measured since the level began.
    measured: u32 = 0,

    const Pipelines = pipelines.Pipelines("probes", .{ .measure = pipelines.Computing{ .shader = "updateProbes" } });

    pub fn init(workshop: *const pipelines.Workshop) !Light {
        return .{ .pipelines = try .init(workshop), .probes = try .init(workshop.gpu, grids.max_probes, .gpu) };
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
