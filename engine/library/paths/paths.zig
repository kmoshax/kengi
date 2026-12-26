//! Ways through a map for games. The engine's package `paths` finds them, in a part of the program that is always quick (quick.zig).
const std = @import("std");
const engine = @import("engine");
const paths = @import("paths");
const Solids = @import("scene").Solids;

/// The game calculates with twice as many digits.
const Place = @Vector(3, f64);

/// Ways, and all that they are made of.
const Finding = opaque {};

extern fn kengi_begin_ways(map: *const Solids, stride: *const paths.Stride, starts: [*]const [3]f32, count: usize) ?*Finding;
extern fn kengi_explore(finding: *Finding, together: paths.Together) void;
extern fn kengi_forget_ways(finding: *Finding) void;
extern fn kengi_go_on(finding: *Finding) void;
extern fn kengi_step(finding: *Finding, who: usize, from: *const [3]f32, to: *const [3]f32, found: *paths.Step) bool;
extern fn kengi_somewhere(finding: *Finding, number: u64, found: *[3]f32) bool;

/// What the game said about its people.
var stride: ?paths.Stride = null;

/// Nothing where no bot can be.
var finding: ?*Finding = null;
/// Looks for them in the background, until all are known.
var finder: ?std.Thread = null;
var is_done: std.atomic.Value(bool) = .init(false);

pub fn begin(size: Place, stair: f64, leap: f64) void {
    if (stride != null) @panic("a game has the ways of only one kind of people");
    stride = .{ .size = single(size), .stair = @floatCast(stair), .leap = @floatCast(leap) };
}

pub const PartOfWorld = struct {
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
    const shared = engine.shared.*;
    var starts: [shared.places.len][3]f32 = undefined;
    for (shared.places[0..shared.place_count], starts[0..shared.place_count]) |place, *start| start.* = place.position;
    const begun = kengi_begin_ways(&shared.map(), &wanted, &starts, shared.place_count) orelse return error.OutOfMemory;
    errdefer kengi_forget_ways(begun);

    is_done.store(false, .monotonic);
    finder = try .spawn(.{}, explore, .{begun});
    finding = begun;
}

fn explore(wanted: *Finding) void {
    kengi_explore(wanted, together);
    is_done.store(true, .release);
}

/// Waits until all are known.
fn finish() void {
    if (finder) |thread| thread.join();
    finder = null;
}

fn forget() void {
    finish();
    if (finding) |old| kengi_forget_ways(old);
    finding = null;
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
