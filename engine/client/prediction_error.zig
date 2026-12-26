const math = @import("math");
const Host = @import("host").Host;

/// How far our own player had to be moved when the server's answers arrived. Only `check` wants to know.
pub const PredictionError = struct {
    measures: bool = false,
    count: u32 = 0,
    /// How often it was more than anybody could overlook.
    seen: u32 = 0,
    worst: f32 = 0,
    guess: math.V3 = @splat(0),
    /// When that was. What moves by itself, such as the view of whoever has fallen, is no mistake.
    clock: f64 = 0,
    /// Until then the server does not know everything that was pressed, so it cannot be where we think.
    excused_until: f64 = 0,

    /// In metres.
    const can_be_seen = 0.002;
    /// The first answers place us in the world, which is not a correction.
    const settling = 30;

    pub fn begin(self: *PredictionError, host: *Host) void {
        if (!self.measures) return;
        self.clock = host.shared.clock_ahead;
        self.guess = eyeOf(host, self.clock);
    }

    pub fn end(self: *PredictionError, host: *Host) void {
        if (!self.measures) return;
        if (self.clock < self.excused_until) return;
        self.count += 1;
        if (self.count <= settling) return;

        const distance = math.length(eyeOf(host, self.clock) - self.guess);
        self.worst = @max(self.worst, distance);
        if (distance > can_be_seen) self.seen += 1;
    }

    /// The server could not use what was pressed, because it came too late or never. After a moment both know the same again.
    pub fn excuse(self: *PredictionError, host: *const Host) void {
        const moment = 0.5;
        self.excused_until = host.shared.clock_ahead + moment;
    }

    /// In how many of a hundred answers.
    pub fn share(self: PredictionError) f32 {
        return @as(f32, @floatFromInt(self.seen)) * 100 / @as(f32, @floatFromInt(@max(1, self.count)));
    }

    /// Where our own player looks from after the newest tick. Nobody sees this picture, so no time passes for it.
    fn eyeOf(host: *Host, clock: f64) math.V3 {
        const shared = host.shared;
        const blend = shared.blend;
        const dt = shared.picture_dt;
        const clock_ahead = shared.clock_ahead;
        shared.blend, shared.picture_dt, shared.clock_ahead = .{ 1, 0, clock };
        shared.through = shared.me;
        host.call(.view);
        shared.blend, shared.picture_dt, shared.clock_ahead = .{ blend, dt, clock_ahead };
        return shared.camera.position;
    }
};
