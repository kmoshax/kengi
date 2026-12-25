//! `kengi check`: plays by itself without a window, takes pictures, and reports what is wrong.
const std = @import("std");
const math = @import("math");
const net = @import("network");
const Shared = @import("bridge").Shared;
const png = @import("images").png;
const Watch = @import("watch").Watch;
const Evidence = @import("evidence.zig").Evidence;
const Things = @import("things.zig").Things;
const Sheet = @import("film.zig").Sheet;
const draw = @import("renderer");
const Match = @import("match.zig").Match;
const Options = @import("options.zig").Options;
const Player = @import("player.zig").Player;
const startRenderer = @import("picture.zig").startRenderer;
const lineUp = @import("poses.zig").lineUp;
const seconds = @import("time.zig").seconds;
const V3 = math.V3;

/// How far a player may be from where the server says, in metres and on average. Whoever touches others cannot know better.
const largest_correction = 0.01;
/// In a picture that took longer, somebody who stops at a wall has moved as far as in a jump.
const longest_picture = 0.025;
/// What looks wrong this seldom is reported, but the check still passes. In percent.
const rare = 1;

/// Two real players over a real connection, and any number of bots. Ends with 1 when something is wrong.
pub fn run(gpa: std.mem.Allocator, io: std.Io, options: Options) !u8 {
    var match: Match = undefined;
    try match.start(gpa, io, options);
    defer match.end();

    // Making scans ready for the first time keeps every thread busy for seconds, and nobody could play beside it.
    match.rests.store(true, .release);
    var players: [2]Player = undefined;
    for (&players) |*player| {
        try player.start(gpa, io, options);
        player.client.prediction_error.measures = true;
    }
    defer for (&players) |*player| player.end();
    match.rests.store(false, .release);

    var renderer = try startRenderer(gpa, io, options, null);
    defer renderer.deinit();
    // Measurements on a strong GPU are compared with each other. A weak one is checked the way it will be played on.
    renderer.resolution.steady = renderer.gpu.strong;
    try renderer.waitForPipelines(players[0].host.shared);

    var watch: Watch = .{};
    renderer.watch = &watch;
    var session: Session = .{ .gpa = gpa, .io = io, .options = options, .match = &match, .players = &players, .renderer = &renderer, .evidence = .{ .gpa = gpa }, .things = .{ .gpa = gpa } };
    defer session.evidence.free();
    defer session.things.free();
    try session.play();
    try session.film();
    match.rests.store(true, .release);
    if (options.problems.len > 0) try session.evidence.save(io, options.problems, renderer.targets.width, renderer.targets.height);

    var text: [8192]u8 = undefined;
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
    match: *Match,
    players: *[2]Player,
    renderer: *draw.Renderer,
    evidence: Evidence,
    things: Things,

    began: i96 = 0,
    last: i96 = 0,
    /// Where the first player looked from in the last picture, and how fast that moved, when it could be told.
    eye: ?struct { at: V3, speed: ?V3 = null } = null,
    /// Metres each player walked.
    walked: [2]f32 = @splat(0),
    pictures: u32 = 0,
    /// Pictures that were timed, and all their milliseconds on the GPU.
    timed_pictures: u32 = 0,
    gpu_ms: f32 = 0,
    cpu_ms: f32 = 0,
    /// How old the hands in them were.
    age_ms: f32 = 0,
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
        if (self.options.film == null) try self.photograph(if (has_many) pose else "");
    }

    /// Goes on playing until the sheet is full.
    fn film(self: *Session) !void {
        const wanted = self.options.film orelse return;
        const targets = &self.renderer.targets;
        var sheet: Sheet = try .init(self.gpa, wanted, targets.width, targets.height);
        defer sheet.free();

        const first = self.time();
        while (!sheet.isFull()) {
            try self.step(self.options.pose);
            if (!sheet.wants(self.time() - first)) continue;
            const before = self.stopTime();
            const pixels = try self.renderer.picture(self.gpa);
            defer self.gpa.free(pixels);
            sheet.add(pixels);
            self.goOn(before);
        }
        try sheet.save(self.io, self.options.picture);
    }

    /// Seconds played.
    fn time(self: *const Session) f32 {
        return seconds(self.last - self.began);
    }

    fn step(self: *Session, pose: []const u8) !void {
        const ready = (try self.renderer.wait()).?;
        const now = net.now(self.io);
        const dt = seconds(now - self.last);
        self.last = now;

        for (self.players, 0..) |*player, i| self.walk(player, i, dt);
        if (pose.len > 0) if (self.options.eye) |eye| lineUp(self.players[0].host.shared, eye, pose);
        const time_now = self.time();
        self.renderer.watch.?.second = time_now;
        try self.players[0].draw(self.renderer, ready, self.options.eye, time_now);
        self.lookForJumps(dt);
        try self.things.look(self.players[0].host.shared, self.renderer.watch.?, dt);
        self.measure(dt);

        // A film shows whatever was drawn last, and that must not be a problem from close by.
        if (self.options.film != null) return;
        if (self.options.problems.len == 0 or !self.evidence.isNeeded(self.renderer.watch.?)) return;
        const before = self.stopTime();
        try self.evidence.collect(self.renderer.watch.?, self.renderer, self.players[0].host.shared, time_now);
        self.goOn(before);
    }

    /// What a player sees must move smoothly, whatever the server says.
    fn lookForJumps(self: *Session, dt: f32) void {
        const at: V3 = self.players[0].host.shared.camera.position;
        const last = self.eye;
        self.eye = .{ .at = at };

        const before = last orelse return;
        const was_placed_elsewhere = math.length(at - before.at) >= 1;
        const can_tell = dt > 0 and dt < longest_picture and !was_placed_elsewhere;
        if (!can_tell) return;

        const speed = (at - before.at) / math.splat(dt);
        self.eye.?.speed = speed;
        const jumped = math.length(speed - (before.speed orelse return)) * dt;
        _ = self.renderer.watch.?.look(.{ .what = "the view jumps", .amount = jumped, .limit = 0.15, .at = at, .who = 0 });
    }

    fn walk(self: *Session, player: *Player, number: usize, dt: f32) void {
        const shared = player.host.shared;
        const from: V3 = shared.camera.position;
        player.advance(net.bots.circle(number, from, self.time(), shared.asked_keys), dt);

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
        self.cpu_ms += self.renderer.times.cpu;
        self.age_ms += self.renderer.times.age;
        self.longest_gap_ms = @max(self.longest_gap_ms, dt * 1000);
    }

    fn photograph(self: *Session, pose: []const u8) !void {
        const path = self.options.picture;
        if (path.len == 0) return;
        const before = self.stopTime();

        const pixels = try self.renderer.picture(self.gpa);
        defer self.gpa.free(pixels);
        var name: [512]u8 = undefined;
        const without_ending = if (std.mem.endsWith(u8, path, ".png")) path[0 .. path.len - 4] else path;
        const file = if (pose.len == 0) path else try std.fmt.bufPrint(&name, "{s}-{s}.png", .{ without_ending, pose });
        try png.write(self.gpa, self.io, file, pixels, self.renderer.targets.width, self.renderer.targets.height);

        self.goOn(before);
    }

    /// Nothing that is done until `goOn` counts as playing.
    fn stopTime(self: *Session) i96 {
        self.match.rests.store(true, .release);
        return net.now(self.io);
    }

    fn goOn(self: *Session, stopped: i96) void {
        const spent = net.now(self.io) - stopped;
        self.began += spent;
        self.last += spent;
        self.match.rests.store(false, .release);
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
        try self.writeMemory();
        if (self.match.host.shared.ledger.change_count > 0) {
            for (self.session.players, 0..) |*player, i| try self.compareChanges(player.host.shared, i);
        }
        try self.writeParts();
        try self.writeFaults();
        try self.out.writeAll(if (self.fine) "all fine\n" else "SOMETHING IS WRONG\n");
    }

    fn writePlayer(self: *Report, player: *const Player, walked: f32, number: usize) !void {
        const client = &player.client;
        const crashes = player.host.crashes;
        const snapshots_behind = (self.match.server.tick_count -| client.newest) / net.every;
        // A slow computer or a bad connection delivers too late what a player does. Only without that is a correction our mistake.
        const missed = self.match.server.players[client.slot].missed;
        const is_corrected = client.prediction_error.average() > largest_correction and missed == 0;
        const plays = client.state == .playing and snapshots_behind < 30 and walked > self.session.options.seconds;
        if (!plays or crashes > 0 or is_corrected) self.fine = false;

        try self.out.print("player {d}: {t}, walked {d:.0} m, {d} snapshots behind, ", .{ number, client.state, walked, snapshots_behind });
        try self.out.print("worst correction {d:.3} m, average {d:.4} m, {d} inputs missed, {d} crashes\n", .{
            client.prediction_error.worst, client.prediction_error.average(), missed, crashes,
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
            seconds(self.match.all_ticks) * 1000 / atLeastOne(self.match.tick_count -| net.rate),
            seconds(self.match.slowest_tick) * 1000,
            kilobytes / self.session.time() / player_count,
        });
        try self.out.print("{d} entities found no place, {d} crashes, {d} code changes\n", .{ host.shared.dropped, host.crashes, host.reloads });
    }

    fn writeDrawing(self: *Report) !void {
        const renderer = self.session.renderer;
        try self.out.print("drawing: {s}, {d}x{d} drawn at {d}x{d}, ", .{
            std.mem.sliceTo(&renderer.gpu.name, 0), renderer.targets.width, renderer.targets.height, renderer.drawn[0], renderer.drawn[1],
        });
        const count = atLeastOne(self.session.timed_pictures);
        try self.out.print("on average GPU {d:.2} ms, CPU {d:.2} ms and shown {d:.1} ms after the hands were read, worst gap between pictures {d:.1} ms\n", .{
            self.session.gpu_ms / count, self.session.cpu_ms / count, self.session.age_ms / count, self.session.longest_gap_ms,
        });
    }

    /// Megabytes on the GPU, for everybody who took some.
    fn writeMemory(self: *Report) !void {
        const account = &self.session.renderer.gpu.account;
        try self.out.print("memory: {d:.0} MB on the GPU,", .{megabytes(account.total() - account.beside_the_card)});
        for (account.all()) |entry| {
            if (entry.bytes > 0) try self.out.print(" {s} {d:.0}", .{ entry.who, megabytes(entry.bytes) });
        }
        if (account.beside_the_card > 0) try self.out.print(", and {d:.0} MB of it FOUND NO PLACE THERE", .{megabytes(account.beside_the_card)});
        try self.out.writeAll("\n");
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

    /// What was seen in the pictures of the first player.
    fn writeFaults(self: *Report) !void {
        for (self.session.renderer.watch.?.faults()) |fault| {
            if (fault.times == 0) continue;
            const share = @as(f32, @floatFromInt(fault.times)) * 100 / atLeastOne(fault.looks);
            if (share > rare) self.fine = false;
            try self.out.print("{s}: {d:.2} % of {d} looks, worst {d:.3} where {d:.3} is fine, after {d:.2} s, number {d} at {d:.1} {d:.1} {d:.1}\n", .{
                fault.what, share, fault.looks, fault.worst, fault.limit, fault.second, fault.who, fault.at[0], fault.at[1], fault.at[2],
            });
        }
    }

    fn writeParts(self: *Report) !void {
        const times = &self.session.renderer.times;
        for (std.enums.values(draw.Part)) |part| try self.out.print("  {t} {d:.2} ms", .{ part, times.parts.get(part) });
        try self.out.writeAll("   (last picture)\n");
    }
};

fn megabytes(bytes: u64) f32 {
    return @as(f32, @floatFromInt(bytes)) / (1 << 20);
}

/// To divide by.
fn atLeastOne(count: anytype) f32 {
    return @floatFromInt(@max(1, count));
}
