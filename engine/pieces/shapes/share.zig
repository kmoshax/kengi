const max_shown = @import("layout.zig").max_shown;
const max_still = @import("layout.zig").max_still;

/// What a game says about its shapes, in the memory that it shares with the engine.
pub const Share = extern struct {
    /// Files that the engine was given.
    count: u32,
    shown_count: u32,
    shown: [max_shown]Shown,
    still: Still,

    /// Before the game says what is in the next picture.
    pub fn clear(self: *Share) void {
        self.shown_count = 0;
        self.still.is_shown = false;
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
    /// It is drawn where a pixel shows at least so many metres, and less than so many.
    finest: f32,
    coarsest: f32,
};

/// Shapes that stay where they are. The game tells of them once, and in each picture only which of them are gone.
pub const Still = extern struct {
    /// Another one each time that the game has told of them.
    telling: u32,
    count: u32,
    list: [max_still]Shown,
    /// Several may have the same number, and are gone together.
    numbers: [max_still]u32,
    gone: Gone,
    is_shown: bool,

    /// A bit for each number.
    pub const Gone = [128]u64;

    pub fn all(self: *const Still) []const Shown {
        return self.list[0..@min(self.count, max_still)];
    }
};
