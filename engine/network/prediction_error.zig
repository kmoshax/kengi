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

    /// Where our own player looks from after the newest tick.
    fn eyeOf(host: *Host) math.V3 {
        const blend = host.shared.blend;
        host.shared.blend = 1;
        host.call(.view);
        host.shared.blend = blend;
        return host.shared.camera.position;
    }
};
