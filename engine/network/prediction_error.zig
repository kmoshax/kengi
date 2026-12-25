const math = @import("math");
const Host = @import("host").Host;

/// How far our own player had to be moved when the server's answers arrived. Only `check` wants to know.
pub const PredictionError = struct {
    measures: bool = false,
    count: u32 = 0,
    worst: f32 = 0,
    sum: f32 = 0,
    guess: math.V3 = @splat(0),

    /// The first answers place us in the world, which is not a correction.
    const settling = 30;

    pub fn begin(self: *PredictionError, host: *Host) void {
        if (self.measures) self.guess = eyeOf(host);
    }

    pub fn end(self: *PredictionError, host: *Host) void {
        if (!self.measures) return;
        self.count += 1;
        if (self.count <= settling) return;

        const distance = math.length(eyeOf(host) - self.guess);
        self.worst = @max(self.worst, distance);
        self.sum += distance;
    }

    pub fn average(self: PredictionError) f32 {
        return self.sum / @as(f32, @floatFromInt(@max(1, self.count)));
    }

    /// Where our own player looks from after the newest tick. Nobody sees this picture, so no time passes for it.
    fn eyeOf(host: *Host) math.V3 {
        const shared = host.shared;
        const blend = shared.blend;
        const dt = shared.picture_dt;
        shared.blend, shared.picture_dt = .{ 1, 0 };
        host.call(.view);
        shared.blend, shared.picture_dt = .{ blend, dt };
        return shared.camera.position;
    }
};
