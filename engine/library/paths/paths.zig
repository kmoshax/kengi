//! Ways through a map for games. The engine's package `paths` finds them, in a part of the program that is always quick (quick.zig).
const std = @import("std");
const engine = @import("engine");
const paths = @import("paths");
const Region = @import("scene").Region;

/// The game calculates with twice as many digits.
const Place = @Vector(3, f64);

/// Ways, and all that they are made of.
const Finding = opaque {};

extern fn kengi_begin_ways(looking: *const paths.Looking) ?*Finding;
extern fn kengi_explore(finding: *Finding, together: paths.Together) void;
extern fn kengi_forget_ways(finding: *Finding) void;
extern fn kengi_go_on(finding: *Finding) void;
extern fn kengi_step(finding: *Finding, who: usize, from: *const [3]f32, to: *const [3]f32, found: *paths.Step) bool;
extern fn kengi_remember_ways(finding: *const Finding, traces: [*]paths.Trace, count: usize) void;
extern fn kengi_recall_ways(finding: *Finding, traces: [*]const paths.Trace, count: usize) void;
extern fn kengi_somewhere(finding: *Finding, number: u64, found: *[3]f32) bool;

/// What the game said about its people.
var stride: ?paths.Stride = null;
/// The name of the regions where they climb.
var ladder: [12]u8 = @splat(0);
/// The name of the places that all ways go over. Without one they go everywhere.
var street: [12]u8 = @splat(0);

/// Nothing where no bot can be.
var finding: ?*Finding = null;
/// Looks for them in the background, until all are known.
var finder: ?std.Thread = null;
var is_done: std.atomic.Value(bool) = .init(false);

pub fn begin(size: Place, stair: f64, leap: f64, climbs: anytype, over: anytype) void {
    if (stride != null) @panic("a game has the ways of only one kind of people");
    stride = .{ .size = single(size), .stair = @floatCast(stair), .leap = @floatCast(leap) };
    ladder = nameOf(climbs.slice());
    street = nameOf(over.slice());
}

fn nameOf(word: []const u8) [12]u8 {
    var name: [12]u8 = @splat(0);
    if (word.len > name.len) @panic("a name on the map has at most 12 letters");
    @memcpy(name[0..word.len], word);
    return name;
}

/// From the program before this one, until all ways are known.
var recalled: ?PartOfWorld.Memory = null;

pub const PartOfWorld = struct {
    /// Where everybody is on their way.
    pub const Memory = [engine.max_players]paths.Trace;

    pub fn remember() Memory {
        var memory: Memory = recalled orelse @splat(.{});
        if (known()) |all| kengi_remember_ways(all, &memory, memory.len);
        return memory;
    }

    pub fn recall(memory: Memory) void {
        recalled = memory;
        goOnAsBefore();
    }

    pub fn begin(_: bool) void {
        forget();
        const shared = engine.shared.*;
        const is_server = shared.me == shared.inputs.len;
        if (!is_server) return;

        look(stride orelse return) catch std.log.warn("nobody finds a way, because there is no memory left", .{});
        if (shared.is_exact) finish();
    }

    pub fn step(_: f32) void {
        if (is_done.load(.acquire)) finish();
        kengi_go_on(known() orelse return);
    }
};

pub fn stepToward(goal: Place, from: Place, who: i64) ?struct { Place, f64, bool } {
    var step: paths.Step = undefined;
    if (!kengi_step(known() orelse return null, @intCast(who), &single(from), &single(goal), &step)) return null;
    return .{ @as(@Vector(3, f32), step.place), step.left, step.leaps };
}

pub fn somewhereOnFoot(number: i64) ?Place {
    var place: [3]f32 = undefined;
    if (!kengi_somewhere(known() orelse return null, @bitCast(number), &place)) return null;
    return @as(@Vector(3, f32), place);
}

fn known() ?*Finding {
    return if (finder == null) finding else null;
}

fn look(wanted: paths.Stride) !void {
    const map = &engine.shared.*.pieces.map;
    const are_all = street[0] != 0;
    var starts: [map.places.items.len][3]f32 = undefined;
    var start_count: usize = 0;
    for (map.places.all()) |*place| {
        if (are_all and !std.mem.eql(u8, &place.name, &street)) continue;
        starts[start_count] = place.position;
        start_count += 1;
    }
    var ladders: [map.regions.items.len]Region = undefined;
    const looking: paths.Looking = .{
        .map = map.walls(),
        .stride = wanted,
        .ladders = &ladders,
        .ladder_count = findLadders(&ladders),
        .starts = &starts,
        .start_count = start_count,
        .are_all = are_all,
    };
    const begun = kengi_begin_ways(&looking) orelse return error.OutOfMemory;
    errdefer kengi_forget_ways(begun);

    is_done.store(false, .monotonic);
    finder = try .spawn(.{}, explore, .{begun});
    finding = begun;
}

fn findLadders(found: []Region) usize {
    var count: usize = 0;
    for (engine.shared.*.pieces.map.regions.all()) |region| {
        if (!std.mem.eql(u8, &region.name, &ladder)) continue;
        found[count] = region;
        count += 1;
    }
    return count;
}

fn explore(wanted: *Finding) void {
    kengi_explore(wanted, together);
    is_done.store(true, .release);
}

/// Waits until all are known.
fn finish() void {
    if (finder) |thread| thread.join();
    finder = null;
    goOnAsBefore();
}

fn goOnAsBefore() void {
    const memory = recalled orelse return;
    kengi_recall_ways(known() orelse return, &memory, memory.len);
    recalled = null;
}

fn forget() void {
    finish();
    if (finding) |old| kengi_forget_ways(old);
    finding = null;
    recalled = null;
}

/// Two of the computer's threads are left to the match and its picture.
fn together(do: *const fn (*anyopaque) callconv(.c) void, with: *anyopaque) callconv(.c) void {
    var threads: [10]?std.Thread = @splat(null);
    const cores = std.Thread.getCpuCount() catch 1;
    for (threads[0..@min(cores -| 2, threads.len)]) |*thread| thread.* = std.Thread.spawn(.{}, callIt, .{ do, with }) catch null;
    do(with);
    for (threads) |thread| if (thread) |running| running.join();
}

fn callIt(do: *const fn (*anyopaque) callconv(.c) void, with: *anyopaque) void {
    do(with);
}

fn single(place: Place) [3]f32 {
    return @as(@Vector(3, f32), @floatCast(place));
}
