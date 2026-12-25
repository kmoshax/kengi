//! `kengi check`: plays by itself without a window, takes pictures, and reports what is wrong.
const std = @import("std");
const math = @import("math");
const net = @import("network");
const Shared = @import("bridge").Shared;
const png = @import("images").png;
const draw = @import("renderer");
const Match = @import("match.zig").Match;
const Options = @import("options.zig").Options;
const Player = @import("player.zig").Player;
const Shaders = @import("picture.zig").Shaders;
const startRenderer = @import("picture.zig").startRenderer;
const lineUp = @import("poses.zig").lineUp;
const seconds = @import("time.zig").seconds;
const V3 = math.V3;

/// Two real players over a real connection, and any number of bots. Ends with 1 when something is wrong.
pub fn run(gpa: std.mem.Allocator, io: std.Io, options: Options) !u8 {
    var match: Match = undefined;
    try match.start(gpa, io, options);
    defer match.end();

    var players: [2]Player = undefined;
    for (&players) |*player| {
        try player.start(gpa, io, options);
        player.client.prediction_error.measures = true;
    }
    defer for (&players) |*player| player.end();

    var shaders: Shaders = .{ .path = options.shaders };
    var renderer = try startRenderer(gpa, io, options, &shaders, null);
    defer renderer.deinit();
    // Measurements on a strong GPU are compared with each other. A weak one is checked the way it will be played on.
    renderer.resolution.steady = renderer.gpu.strong;

    var session: Session = .{ .gpa = gpa, .io = io, .options = options, .players = &players, .renderer = &renderer };
    try session.play();

    var text: [2048]u8 = undefined;
    var report: Report = .{ .out = .fixed(&text), .match = &match, .session = &session };
    try report.write();
    std.debug.print("{s}", .{report.out.buffered()});
    return @intFromBool(!report.fine);
}

/// Lets both players walk around, and draws what the first one sees.
const Session = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    options: Options,
    players: *[2]Player,
    renderer: *draw.Renderer,

    began: i96 = 0,
    last: i96 = 0,
    /// Metres each player walked.
    walked: [2]f32 = @splat(0),
    pictures: u32 = 0,
    /// Pictures that were timed, and all their milliseconds on the GPU.
    timed_pictures: u32 = 0,
    gpu_ms: f32 = 0,
    longest_gap_ms: f32 = 0,

    fn play(self: *Session) !void {
        var poses = std.mem.splitScalar(u8, self.options.pose, ',');
        var pose = poses.next().?;
        const has_many = poses.peek() != null;

        self.began = net.now(self.io);
        self.last = self.began;
        while (self.time() < self.options.seconds) {
            // Each pose but the first gets one second at the end.
            const seconds_needed: f32 = if (poses.peek() == null) 0 else @floatFromInt(std.mem.countScalar(u8, poses.rest(), ',') + 1);
            if (seconds_needed > 0 and self.time() > self.options.seconds - seconds_needed) {
                try self.photograph(pose);
                pose = poses.next().?;
            }
            try self.step(pose);
            std.Io.sleep(self.io, .fromMilliseconds(4), .awake) catch {};
        }
        try self.photograph(if (has_many) pose else "");
    }

    /// Seconds played.
    fn time(self: *const Session) f32 {
        return seconds(self.last - self.began);
    }

    fn step(self: *Session, pose: []const u8) !void {
        const now = net.now(self.io);
        const dt = seconds(now - self.last);
        self.last = now;

        for (self.players, 0..) |*player, i| self.walk(player, i, dt);
        if (pose.len > 0) if (self.options.eye) |eye| lineUp(self.players[0].host.shared, eye, pose);
        try self.players[0].draw(self.renderer, self.options.eye, self.time());
        self.measure(dt);
    }

    fn walk(self: *Session, player: *Player, number: usize, dt: f32) void {
        const shared = player.host.shared;
        const from: V3 = shared.camera.position;
        player.advance(net.bots.circle(number, from, self.time(), shared.button_count), dt);

        const distance = math.length(@as(V3, shared.camera.position) - from);
        const was_placed_elsewhere = distance >= 1;
        if (!was_placed_elsewhere) self.walked[number] += distance;
    }

    fn measure(self: *Session, dt: f32) void {
        // A weak GPU needs a moment to find the size it can keep up with.
        const settling: u32 = if (self.renderer.gpu.strong) 30 else 120;
        self.pictures += 1;
        if (self.pictures <= settling) return;

        self.timed_pictures += 1;
        self.gpu_ms += self.renderer.times.total;
        self.longest_gap_ms = @max(self.longest_gap_ms, dt * 1000);
    }

    /// Saving a picture does not count as playing.
    fn photograph(self: *Session, pose: []const u8) !void {
        const path = self.options.picture;
        if (path.len == 0) return;
        const before = net.now(self.io);

        const pixels = try self.renderer.picture(self.gpa);
        defer self.gpa.free(pixels);
        var name: [512]u8 = undefined;
        const without_ending = if (std.mem.endsWith(u8, path, ".png")) path[0 .. path.len - 4] else path;
        const file = if (pose.len == 0) path else try std.fmt.bufPrint(&name, "{s}-{s}.png", .{ without_ending, pose });
        try png.write(self.gpa, self.io, file, pixels, self.renderer.targets.width, self.renderer.targets.height);

        const spent = net.now(self.io) - before;
        self.began += spent;
        self.last += spent;
    }
};

const Report = struct {
    out: std.Io.Writer,
    match: *Match,
    session: *const Session,
    fine: bool = true,

    fn write(self: *Report) !void {
        for (self.session.players, self.session.walked, 0..) |*player, walked, i| try self.writePlayer(player, walked, i);
        try self.writeServer();
        try self.writeDrawing();
        if (self.match.host.shared.ledger.change_count > 0) {
            for (self.session.players, 0..) |*player, i| try self.compareChanges(player.host.shared, i);
        }
        try self.writeParts();
        try self.out.writeAll(if (self.fine) "all fine\n" else "SOMETHING IS WRONG\n");
    }

    fn writePlayer(self: *Report, player: *const Player, walked: f32, number: usize) !void {
        const client = &player.client;
        const crashes = player.host.crashes;
        const snapshots_behind = (self.match.server.tick_count -| client.newest) / net.every;
        const plays = client.state == .playing and snapshots_behind < 30 and walked > self.session.options.seconds;
        if (!plays or crashes > 0) self.fine = false;

        try self.out.print("player {d}: {t}, walked {d:.0} m, {d} snapshots behind, ", .{ number, client.state, walked, snapshots_behind });
        try self.out.print("worst correction {d:.3} m, average {d:.4} m, {d} crashes\n", .{
            client.prediction_error.worst, client.prediction_error.average(), crashes,
        });
    }

    fn writeServer(self: *Report) !void {
        const server = &self.match.server;
        const host = &self.match.host;
        if (host.crashes > 0 or host.shared.dropped > 0) self.fine = false;

        const kilobytes = @as(f32, @floatFromInt(server.wire.sent)) / 1000;
        const player_count: f32 = @floatFromInt(self.session.players.len);
        try self.out.print("server: {d} players, tick {d:.3} ms average, {d:.3} ms worst, {d:.0} kB/s to each player, ", .{
            server.count(),
            seconds(self.match.all_ticks) * 1000 / atLeastOne(server.tick_count -| net.rate),
            seconds(self.match.slowest_tick) * 1000,
            kilobytes / self.session.time() / player_count,
        });
        try self.out.print("{d} lost events, {d} crashes, {d} code changes\n", .{ host.shared.dropped, host.crashes, host.reloads });
    }

    fn writeDrawing(self: *Report) !void {
        const renderer = self.session.renderer;
        try self.out.print("drawing: {s}, {d}x{d} drawn at {d}x{d}, ", .{
            std.mem.sliceTo(&renderer.gpu.name, 0), renderer.targets.width, renderer.targets.height, renderer.drawn[0], renderer.drawn[1],
        });
        try self.out.print("GPU {d:.2} ms average, worst gap between pictures {d:.1} ms\n", .{
            self.session.gpu_ms / atLeastOne(self.session.timed_pictures), self.session.longest_gap_ms,
        });
    }

    /// What a player has is always the beginning of what the server has.
    fn compareChanges(self: *Report, shared: *const Shared, number: usize) !void {
        const ledger = &shared.ledger;
        const server = &self.match.host.shared.ledger;
        const all = std.mem.sliceAsBytes(server.changes[0..server.change_count]);
        const have = std.mem.sliceAsBytes(ledger.changes[0..ledger.change_count]);
        const same = std.mem.startsWith(u8, all, have) and ledger.change_count + 200 > server.change_count;
        if (!same) self.fine = false;

        try self.out.print("ledger of player {d}: {d} of {d} changes, {s}\n", .{
            number,
            ledger.change_count,
            server.change_count,
            if (same) "the same as the server" else "DIFFERENT from the server",
        });
    }

    fn writeParts(self: *Report) !void {
        const times = &self.session.renderer.times;
        for (std.enums.values(draw.Part)) |part| try self.out.print("  {t} {d:.2} ms", .{ part, times.parts.get(part) });
        try self.out.writeAll("   (last picture)\n");
    }
};

/// To divide by.
fn atLeastOne(count: anytype) f32 {
    return @floatFromInt(@max(1, count));
}
