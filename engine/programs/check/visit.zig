//! Whether the server that people play with works. A check decides its match itself, so that it is always the same one, and never starts that
//! program. So at the end somebody joins it for a moment, as they do who play in a window.
const std = @import("std");
const client = @import("client");
const net = @import("network");
const seconds = client.seconds;

const Visit = @This();

/// Until the world of the server was there. Nothing when it never came.
joined_after: ?f32 = null,
/// What went wrong, if anything did.
reason: ?anyerror = null,

/// In seconds. A busy computer takes its time.
const patience = 60;
const stay = 0.5;
const pause = 10 * std.time.ns_per_ms;

pub fn make(gpa: std.mem.Allocator, io: std.Io, options: *const client.Options, program: []const u8) Visit {
    var visit: Visit = .{};
    visit.join(gpa, io, options.*, program) catch |reason| {
        visit.reason = reason;
    };
    return visit;
}

fn join(self: *Visit, gpa: std.mem.Allocator, io: std.Io, options: client.Options, program: []const u8) !void {
    const began = net.realNow(io);
    var server: client.Neighbour = try .start(io, &.{ program, "--owned", "--game", options.game, "--map", options.map, "--bots", "4" });
    defer server.end();
    const address = while (seconds(net.realNow(io) - began) < patience) {
        if (try server.address()) |known| break known;
        try std.Io.sleep(io, .fromNanoseconds(pause), .awake);
    } else return error.ServerNeverStarts;

    var player: client.Player = undefined;
    try player.start(gpa, .{ .io = io }, options, address);
    defer player.end();
    while (seconds(net.realNow(io) - began) < (self.joined_after orelse patience) + stay) {
        try std.Io.sleep(io, .fromNanoseconds(pause), .awake);
        player.advance(.{}, seconds(pause));
        if (player.hasLost()) return error.ServerRefuses;
        if (self.joined_after == null and player.sees()) self.joined_after = seconds(net.realNow(io) - began);
    }
    if (self.joined_after == null) return error.WorldNeverComes;
}
