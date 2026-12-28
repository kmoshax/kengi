//! What games ask thousands of times for every picture, and what takes long. It is a program part of its own, so that it is as quick as it can be also in
//! a game that is compiled in a second while somebody changes it.
const std = @import("std");
const math = @import("math");
const paths = @import("paths");
const physics = @import("physics");
const Region = @import("scene").Region;
const Solids = @import("scene").Solids;

/// `walls.zig` has already looked at what it asks, so a mistake in here is said in short.
pub const panic = std.debug.simple_panic;

export fn kengi_noise(x: f32, y: f32, z: f32, octaves: u32) f32 {
    const point: math.V3 = .{ x, y, z };
    return if (octaves == 1) math.noise(point) else math.roughNoise(point, octaves);
}

export fn kengi_gather(crowd: *physics.Crowd) void {
    crowd.gather();
}

/// What it found is in the crowd.
export fn kengi_near(crowd: *physics.Crowd, place: *const [3]f32, reach: f32) void {
    _ = crowd.near(place.*, reach);
}

export fn kengi_on_way(crowd: *physics.Crowd, from: *const [3]f32, along: *const [3]f32, reach: f32) void {
    _ = crowd.onWay(from.*, along.*, reach);
}

var driving: physics.vehicle.Paper = undefined;

/// One step of something that drives.
export fn kengi_drive(
    near: *const physics.Near,
    make: *const physics.Make,
    state: *physics.vehicle.State,
    wish: *const physics.vehicle.Wish,
    others: [*]physics.Heavy,
    other_count: usize,
    seconds: f32,
    jolt: *physics.vehicle.Jolt,
) void {
    jolt.* = physics.vehicle.drive(&driving, near, make, state, wish.*, others[0..other_count], seconds);
}

/// Ways, and all that they are made of.
const Finding = struct {
    /// The map as it was when this began. A level may end at any time.
    memory: std.heap.ArenaAllocator,
    ways: paths.Paths,
    starts: []const [3]f32,

    fn begin(map: Solids, ladders: []const Region, stride: paths.Stride, starts: []const [3]f32, are_all: bool) !*Finding {
        const self = try gpa.create(Finding);
        errdefer gpa.destroy(self);
        self.* = .{ .memory = .init(gpa), .ways = undefined, .starts = undefined };
        errdefer self.memory.deinit();

        const arena = self.memory.allocator();
        const own: Solids = .{
            .list = try arena.dupe(@TypeOf(map.list[0]), map.list),
            .planes = try arena.dupe(@TypeOf(map.planes[0]), map.planes),
            .groups = try arena.dupe(@TypeOf(map.groups[0]), map.groups),
        };
        self.starts = try arena.dupe([3]f32, starts);
        self.ways = .init(gpa, own, try arena.dupe(Region, ladders), stride, are_all);
        return self;
    }

    fn free(self: *Finding) void {
        self.ways.free();
        self.memory.deinit();
        gpa.destroy(self);
    }
};

const gpa = std.heap.smp_allocator;

/// To look for all ways that lead away from these places. Nothing when there is no memory for it.
export fn kengi_begin_ways(looking: *const paths.Looking) ?*Finding {
    return Finding.begin(looking.map, looking.ladders[0..looking.ladder_count], looking.stride, looking.starts[0..looking.start_count], looking.are_all) catch null;
}

/// Takes a second or so, and nobody may ask for a way before the end. What was found until there was no memory left is still good.
export fn kengi_explore(finding: *Finding, together: paths.Together) void {
    finding.ways.explore(finding.starts, together) catch {};
}

export fn kengi_forget_ways(finding: *Finding) void {
    finding.free();
}

/// Comes once in every tick.
export fn kengi_go_on(finding: *Finding) void {
    finding.ways.goOn();
}

export fn kengi_step(finding: *Finding, who: usize, from: *const [3]f32, to: *const [3]f32, found: *paths.Step) bool {
    found.* = (finding.ways.step(who, from.*, to.*) catch null) orelse return false;
    return true;
}

export fn kengi_remember_ways(finding: *const Finding, traces: [*]paths.Trace, count: usize) void {
    for (traces[0..count], 0..) |*trace, who| trace.* = finding.ways.traceOf(who);
}

/// Whoever finds no memory for it looks for a new way.
export fn kengi_recall_ways(finding: *Finding, traces: [*]const paths.Trace, count: usize) void {
    for (traces[0..count], 0..) |trace, who| finding.ways.recall(who, trace) catch return;
}

export fn kengi_somewhere(finding: *const Finding, number: u64, found: *[3]f32) bool {
    found.* = finding.ways.somewhere(number) orelse return false;
    return true;
}
