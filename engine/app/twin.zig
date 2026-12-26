//! Whether a match that was saved goes on as if nobody had stopped. The file is read by a second program, and then both play the same
//! ticks. Whatever they do not do alike was remembered somewhere outside of the world, so it is also lost when the game crashes.
const std = @import("std");
const bridge = @import("bridge");
const net = @import("network");
const Host = @import("host").Host;
const Input = @import("input").Input;
const level = @import("level.zig");
const Match = @import("match.zig").Match;
const Saved = @import("saved.zig").Saved;
const Saver = @import("saved.zig").Saver;
const Shared = bridge.Shared;

/// How long both play.
pub const ticks = 2 * net.rate;

/// The first number that was not the same.
pub const Difference = struct {
    /// After so many ticks.
    after: u32,
    field: ?bridge.Field,
    /// Which of these entities.
    slot: usize,
    as_it_was: i64,
    as_it_goes_on: i64,

    pub fn write(self: *const Difference, out: *std.Io.Writer) !void {
        try out.print("after {d} ticks ", .{self.after});
        if (self.field) |*field| try out.print("{s} {d} has another \"{s}\"", .{ textOf(&field.entity), self.slot, textOf(&field.name) });
        try out.print(": {d} as it was, {d} as it goes on", .{ self.as_it_was, self.as_it_goes_on });
    }
};

/// Nothing when they stay the same. The match is over afterwards, and the file stays there.
pub fn compare(gpa: std.mem.Allocator, match: *Match, path: []const u8) !?Difference {
    const io = match.clock.io;
    var saver: Saver = try .init(gpa, io, path);
    try saver.end(&match.server);
    const saved: Saved = try .read(gpa, io, path);
    defer saved.free(gpa);

    const options = &match.options;
    var other: Host = try .init(gpa, io, options.game, options.patience());
    defer other.deinit();
    try level.enter(&other, options.map, options.world);
    options.describe(&other.shared.pieces);
    other.shared.is_exact = true;
    other.shared.dt = net.step;
    other.shared.me = match.host.shared.me;
    other.shared.asked_keys = match.host.shared.asked_keys;
    try other.goOnWith(try saved.world());

    const own = match.host.shared;
    if (differenceOf(own, other.shared, 0)) |found| return found;
    for (1..ticks + 1) |passed| {
        const tick = saved.about.tick + @as(u32, @intCast(passed));
        const inputs = match.server.inputsAt(tick);
        for ([_]*Host{ &match.host, &other }) |host| {
            host.shared.inputs = inputs;
            host.shared.tick = tick;
            host.shared.clock = net.clockAt(tick);
            host.call(.tick);
        }
        if (differenceOf(own, other.shared, @intCast(passed))) |found| return found;
    }
    return null;
}

fn differenceOf(one: *const Shared, other: *const Shared, after: u32) ?Difference {
    for (one.kept[0..one.kept_count], other.kept[0..one.kept_count], 0..) |was, goes_on, place| {
        if (was == goes_on) continue;
        const field, const slot = fieldAt(one, place) orelse .{ null, 0 };
        return .{ .after = after, .field = field, .slot = slot, .as_it_was = was, .as_it_goes_on = goes_on };
    }
    return null;
}

fn fieldAt(shared: *const Shared, place: usize) ?struct { bridge.Field, usize } {
    for (shared.fields[0..shared.field_count]) |field| {
        if (place < field.first or (place - field.first) % field.stride != 0) continue;
        const slot = (place - field.first) / field.stride;
        if (slot < field.count) return .{ field, slot };
    }
    return null;
}

fn textOf(name: []const u8) []const u8 {
    return std.mem.sliceTo(name, 0);
}
