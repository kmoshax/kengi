const math = @import("math");
const Grid = @import("grid.zig").Grid;
const V3 = math.V3;
const Cells = @Vector(3, i32);

/// How light is measured in one world: where the probes stand, and how many of them measure in each picture.
pub const Plan = struct {
    /// With fewer a single ray decides too much: then red light lies where none belongs.
    pub const rounds_after_jump = 4;

    grid: Grid,
    /// The first probe in each direction, where they move along with the eye.
    window: [3]i32 = @splat(0),
    /// Those around the eye, which are measured again and again: the first of them, and how many in each direction.
    near: [3]i32,
    near_count: [3]i32,
    /// Many at once for a new world, until all near ones had so many turns.
    at_first: u32,
    first_rounds: u32 = 2,
    /// More than usual where the eye has jumped, until all near ones had `rounds_after_jump` turns. Somebody watches, so not as many as at
    /// first.
    after_jump: u32 = 0,
    /// Near ones in each picture after that, and as many of all others.
    usual: u32,
    elsewhere: u32 = 0,
    /// At least so much of what a probe knew is replaced by the light it finds.
    fresh: f32 = 0,
    /// Beyond the probes is the light of open land. It takes over so many steps before the last probe, where probes come and go.
    border: f32 = 4,

    /// For a world that all probes together fill.
    pub fn still(grid: Grid, eye: V3, usual: u32, strong: bool) Plan {
        const wanted: Cells = .{ 24, 10, 24 };
        const all: Cells = grid.count;
        const count = @min(wanted, all);
        const middle = grid.cellAt(eye) - @divTrunc(count, @as(Cells, @splat(2)));
        return .{
            .grid = grid,
            .near = @max(@as(Cells, @splat(0)), @min(middle, all - count)),
            .near_count = count,
            .at_first = if (strong) 4096 else 1024,
            .after_jump = usual * 5,
            .usual = usual,
            .elsewhere = usual / 3,
            .border = 0,
        };
    }
};
