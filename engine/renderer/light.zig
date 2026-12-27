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
    /// How many were measured since the level began, around the eye and among all.
    near: u32 = 0,
    far: Far = .{},
    /// Where those around the eye began in the last picture, and how many are still to be measured since it jumped.
    near_from: @Vector(3, i32) = @splat(0),
    unsettled: u32 = 0,

    const Pipelines = drawing.Pipelines("probes", .{
        .open = drawing.Computing{ .shader = "lookAtSky" },
        .measure = drawing.Computing{ .shader = "updateProbes" },
    });

    pub fn init(gpu: *vk.Gpu) !Light {
        return .{ .probes = try unmeasured(gpu, 1) };
    }

    pub fn free(self: Light, gpu: *vk.Gpu) void {
        self.pipelines.free(gpu);
        self.probes.free(gpu);
    }

    /// Starts over when the level is another one.
    fn moveTo(self: *Light, gpu: *vk.Gpu, grid: Grid) !void {
        if (grid.level == self.grid.level) return;
        const probes = try unmeasured(gpu, grid.total());
        self.probes.free(gpu);
        self.probes = probes;
        self.grid = grid;
        self.near = 0;
        self.far = .{};
    }

    /// The one after them all stands for open land.
    fn unmeasured(gpu: *vk.Gpu, count: u32) !vk.Buffer(shaders.Probe) {
        const probes: vk.Buffer(shaders.Probe) = try .init(gpu, count + 1, .gpu);
        @memset(std.mem.sliceAsBytes(probes.items), 0);
        return probes;
    }

    /// Chooses the probes to measure in this picture. When all has some light, only a `share` of what is usual is done.
    pub fn describe(self: *Light, gpu: *vk.Gpu, frame: *shaders.Frame, plan: Plan, share: f32) !void {
        try self.moveTo(gpu, plan.grid);
        frame.probes = self.probes.address;
        frame.open = self.probes.address.plus(self.grid.total());
        frame.grid = self.grid.count;
        frame.spacing = self.grid.spacing;
        frame.corner = self.grid.corner;
        frame.window = plan.window;
        frame.fresh = plan.fresh;
        frame.border = plan.border;
        self.choose(frame, plan, share);
    }

    /// Rough ones first, so that everything has some light at once. Then those around the eye, and from then on some of both.
    fn choose(self: *Light, frame: *shaders.Frame, plan: Plan, share: f32) void {
        const usual = partOf(plan.usual, share);
        const near_total: u32 = @intCast(plan.near_count[0] * plan.near_count[1] * plan.near_count[2]);
        const is_rough = plan.elsewhere > 0 and self.far.step > 1 and self.far.rounds == 0;
        const is_new = self.near < near_total * plan.first_rounds;

        if (self.hasJumped(plan)) self.unsettled = near_total * Plan.rounds_after_jump;
        self.near_from = plan.near;

        const near = if (is_rough) 0 else if (is_new) plan.at_first else if (self.unsettled > 0) @max(usual, partOf(plan.after_jump, share)) else usual;
        frame.near = plan.near;
        frame.near_count = plan.near_count;
        frame.near_updates = @min(near, near_total);
        self.near +|= frame.near_updates;
        self.unsettled -|= frame.near_updates;

        const far = if (is_rough) plan.at_first else if (is_new) 0 else partOf(plan.elsewhere, share);
        frame.far_step = self.far.step;
        frame.far_first = self.far.first;
        frame.far_updates = self.far.take(self.grid, far);
    }

    fn partOf(count: u32, share: f32) u32 {
        return @ceil(@as(f32, @floatFromInt(count)) * share);
    }

    /// Whether most probes around the eye are not those of the last picture.
    fn hasJumped(self: *const Light, plan: Plan) bool {
        const moved = @abs(@as(@Vector(3, i32), plan.near) - self.near_from);
        const count: @Vector(3, u32) = @intCast(@as(@Vector(3, i32), plan.near_count));
        return @reduce(.Or, moved > count / @as(@Vector(3, u32), @splat(2)));
    }

    /// Measures light for the picture that was described.
    pub fn compute(self: *const Light, commands: vk.c.VkCommandBuffer, frame: *const shaders.Frame) void {
        vk.compute(commands, self.pipelines.get(.open), 1, 1);
        vk.compute(commands, self.pipelines.get(.measure), frame.near_updates + frame.far_updates, 1);
    }
};

/// The next one among all: first every fourth in each direction, then every second, then each, and that again and again.
const Far = struct {
    step: i32 = shaders.coarsest_step,
    first: u32 = 0,
    rounds: u32 = 0,

    /// Gives how many are left to measure with this step, but not more than wanted.
    fn take(self: *Far, grid: Grid, wanted: u32) u32 {
        const total = grid.every(self.step).total();
        const taken = @min(wanted, total - self.first);
        self.first += taken;
        if (self.first < total) return taken;

        self.first = 0;
        self.step = if (self.step > 1) @divExact(self.step, 2) else shaders.coarsest_step;
        if (self.step == shaders.coarsest_step) self.rounds += 1;
        return taken;
    }
};
