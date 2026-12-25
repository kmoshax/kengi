const Grid = @import("grid.zig").Grid;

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
    /// Beyond the probes is the light of open land. It takes over so many steps before the last probe, where probes come and go.
    border: f32 = 4,

    pub fn still(grid: Grid, usual: u32, strong: bool) Plan {
        return .{
            .grid = grid,
            .at_first = if (strong) 4096 else 1024,
            .usual = usual,
            .settled = if (strong) usual / 2 else usual,
            .border = 0,
        };
    }

    pub fn amount(self: Plan, rounds: u32) u32 {
        const settled_rounds = 12;
        if (rounds < self.first_rounds) return self.at_first;
        return if (rounds < settled_rounds) self.usual else self.settled;
    }
};
