/// The most that are drawn in one picture.
pub const max_shown = 1024;

/// What a game says about its shapes, in the memory that it shares with the engine.
pub const Share = extern struct {
    /// Files that the engine was given.
    count: u32,
    shown_count: u32,
    shown: [max_shown]Shown,

    /// Before the game says what is in the next picture.
    pub fn clear(self: *Share) void {
        self.shown_count = 0;
    }

    /// Before somebody looks from elsewhere.
    pub fn leaveEye(self: *Share) void {
        var kept: u32 = 0;
        for (self.list()) |one| {
            if (one.is_in_front) continue;
            self.shown[kept] = one;
            kept += 1;
        }
        self.shown_count = kept;
    }

    pub fn list(self: *const Share) []const Shown {
        return self.shown[0..@min(self.shown_count, max_shown)];
    }
};

/// One shape to draw.
pub const Shown = extern struct {
    /// By its place among all files.
    shape: u32,
    /// Who draws it, the same from one picture to the next.
    painter: u32,
    at: [3]f32,
    yaw: f32,
    pitch: f32,
    roll: f32,
    dye: [3]f32,
    is_in_front: bool,
};
