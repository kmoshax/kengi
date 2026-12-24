//! `kengi check`: plays by itself without a window, takes pictures, and reports what is wrong.
const std = @import("std");
const net = @import("network");
const draw = @import("renderer");
const math = @import("math");
const memory = @import("bridge");
const Expression = @import("characters").Expression;
const png = @import("images").png;
const Options = @import("options.zig").Options;
const running = @import("match.zig");
const Renderer = draw.Renderer;
const Shared = memory.Shared;
const Match = running.Match;
const Player = running.Player;
const seconds = running.seconds;
const V3 = math.V3;
const splat = math.splat;

/// Two real players over a real connection, and any number of bots. Ends with 1 when something is wrong.
pub fn run(gpa: std.mem.Allocator, io: std.Io, o: Options) !u8 {
    var match: Match = undefined;
    try match.start(gpa, io, o);
    defer match.end();
    var players: [2]Player = undefined;
    for (&players) |*p| {
        try p.start(gpa, io, o);
        p.client.measure = true;
    }
    defer for (&players) |*p| p.end();
    var shaders: running.Shaders = .{ .path = o.shaders };
    var r = try running.renderer(gpa, io, o, &shaders, null);
    defer r.deinit();
    // Measurements on a strong GPU are compared with each other. A weak one is checked the way it will be played on.
    r.steady = r.gpu.strong;

    const seen = try watch(gpa, io, o, &players, &r);
    var out: [2048]u8 = undefined;
    var w: std.Io.Writer = .fixed(&out);
    const fine = try report(&w, o, &match, &players, &r, seen);
    std.debug.print("{s}", .{w.buffered()});
    return @intFromBool(!fine);
}

/// What was measured while playing.
const Seen = struct {
    /// Seconds played, without the time it took to save pictures.
    time: f32 = 0,
    /// Metres each player walked.
    walked: [2]f32 = @splat(0),
    /// Pictures that were timed, and all their milliseconds on the GPU.
    pictures: u32 = 0,
    gpu_ms: f32 = 0,
    /// The longest time between two pictures, in milliseconds.
    gap: f32 = 0,
};

/// Lets both players walk around for as long as the options say, and draws what the first one sees.
fn watch(gpa: std.mem.Allocator, io: std.Io, o: Options, players: *[2]Player, r: *Renderer) !Seen {
    var seen: Seen = .{};
    // A weak GPU needs a moment to find the size it can keep up with.
    const settle: u32 = if (r.gpu.strong) 30 else 120;
    var began = net.now(io);
    var last = began;
    var frames: u32 = 0;
    var poses = std.mem.splitScalar(u8, o.pose, ',');
    var pose = poses.next().?;
    const many = poses.peek() != null;
    while (seconds(last - began) < o.seconds) {
        // Every pose but the last gets a second after the start.
        if (poses.peek() != null and seconds(last - began) > o.seconds - @as(f32, @floatFromInt(std.mem.countScalar(u8, poses.rest(), ',') + 1))) {
            const before = net.now(io);
            try photograph(gpa, io, r, o.picture, pose);
            // Saving a picture does not count as playing.
            const spent = net.now(io) - before;
            began += spent;
            last += spent;
            pose = poses.next().?;
        }
        const time = net.now(io);
        const dt = seconds(time - last);
        last = time;
        for (players, &seen.walked, 0..) |*p, *walked, i| {
            const from: V3 = p.host.shared.camera.position;
            p.advance(net.bots.circle(i, from, seconds(time - began), p.host.shared.button_count), dt);
            // Longer than any step is being placed somewhere, not walking.
            const moved = math.length(@as(V3, p.host.shared.camera.position) - from);
            if (moved < 1) walked.* += moved;
        }
        if (o.pose.len > 0) if (o.eye) |eye| lineUp(players[0].host.shared, eye, pose);
        try players[0].draw(r, o.eye, seconds(time - began));
        frames += 1;
        if (frames > settle) {
            seen.pictures += 1;
            seen.gpu_ms += r.gpu_ms;
            seen.gap = @max(seen.gap, dt * 1000);
        }
        std.Io.sleep(io, .fromMilliseconds(4), .awake) catch {};
    }
    seen.time = seconds(last - began);
    if (o.picture.len > 0) try photograph(gpa, io, r, o.picture, if (many) pose else "");
    return seen;
}

/// Writes down how it went. True when everything is fine.
fn report(w: *std.Io.Writer, o: Options, match: *Match, players: *[2]Player, r: *const Renderer, seen: Seen) !bool {
    const server = &match.server;
    const real = match.host.shared;
    var fine = match.host.crashes == 0 and real.dropped == 0;
    for (players, seen.walked, 0..) |*p, walked, i| {
        const cl = &p.client;
        const late = (server.tick_count -| cl.newest) / net.every;
        if (late >= 30 or cl.state != .playing or p.host.crashes > 0 or walked <= o.seconds) fine = false;
        try w.print("player {d}: {t}, walked {d:.0} m, {d} snapshots behind, worst correction {d:.3} m, average {d:.4} m, {d} crashes\n", .{
            i, cl.state, walked, late, cl.worst, cl.sum / whole(cl.measured), p.host.crashes,
        });
    }
    try w.print("server: {d} players, tick {d:.3} ms average, {d:.3} ms worst, {d:.0} kB/s to each player, {d} lost events, {d} crashes, {d} code changes\n", .{
        server.count(),
        seconds(match.total) * 1000 / whole(server.tick_count -| net.rate),
        seconds(match.slowest) * 1000,
        @as(f32, @floatFromInt(server.wire.sent)) / 1000 / seen.time / 2,
        real.dropped,
        match.host.crashes,
        match.host.reloads,
    });
    try w.print("drawing: {s}, {d}x{d} drawn at {d}x{d}, GPU {d:.2} ms average, worst gap between pictures {d:.1} ms\n", .{
        std.mem.sliceTo(&r.gpu.name, 0), r.width, r.height, r.drawn[0], r.drawn[1], seen.gpu_ms / whole(seen.pictures), seen.gap,
    });
    if (real.change_count > 0) for (players, 0..) |*p, i| {
        // What a player has is always the beginning of what the server has.
        const all = real.changes[0..real.change_count];
        const have = p.host.shared.changes[0..p.host.shared.change_count];
        const same = have.len <= all.len and have.len + 200 > all.len and
            std.mem.eql(u8, std.mem.sliceAsBytes(have), std.mem.sliceAsBytes(all[0..@min(have.len, all.len)]));
        if (!same) fine = false;
        try w.print("blocks of player {d}: {d} of {d} changes, {s}\n", .{
            i, have.len, all.len, if (same) "the same as the server" else "DIFFERENT from the server",
        });
    };
    for (draw.parts, r.part_ms) |name, ms| try w.print("  {s} {d:.2} ms", .{ name, ms });
    try w.print("   (last picture)\n{s}\n", .{if (fine) "all fine" else "SOMETHING IS WRONG"});
    return fine;
}
/// To divide by, so never zero.
fn whole(n: anytype) f32 {
    return @floatFromInt(@max(1, n));
}

fn photograph(gpa: std.mem.Allocator, io: std.Io, r: *Renderer, path: []const u8, pose: []const u8) !void {
    const rgba = try r.picture(gpa);
    defer gpa.free(rgba);
    var name: [512]u8 = undefined;
    const end = if (std.mem.endsWith(u8, path, ".png")) path.len - 4 else path.len;
    const full = if (pose.len == 0) path else try std.fmt.bufPrint(&name, "{s}-{s}.png", .{ path[0..end], pose });
    try png.write(gpa, io, full, rgba, r.width, r.height);
}

/// Puts one of each character in front of the camera, to look at them closely. They stand 1.45 m below the eye.
fn lineUp(s: *Shared, eye: memory.Camera, pose: []const u8) void {
    const mood = std.meta.stringToEnum(Expression, pose);
    const near: f32 = if (mood != null) 1.1 else 2.9;
    const gap: f32 = if (mood != null) 0.5 else 1.05;
    const forward = math.aim(eye.yaw, 0);
    const right = math.cross(forward, .{ 0, 1, 0 });

    s.body_count = s.model_count;
    for (s.bodies[0..s.model_count], 0..) |*body, i| {
        const aside = (@as(f32, @floatFromInt(i)) - @as(f32, @floatFromInt(s.model_count - 1)) * 0.5) * gap;
        body.* = posed(pose, eye.yaw);
        body.feet = @as(V3, eye.position) + forward * splat(near) + right * splat(aside) - V3{ 0, 1.45, 0 };
        body.key = 1 << 24 | @as(u32, @intCast(i));
        body.model = @intCast(i);
        if (mood) |m| body.mood = @backingInt(m);
        if (body.holds_bar) holdStick(s, body);
    }
}

/// Facing the camera, unless the pose is better seen from another side.
fn posed(pose: []const u8, camera_yaw: f32) memory.DrawBody {
    var body: memory.DrawBody = .{
        .feet = @splat(0),
        .yaw = camera_yaw + std.math.pi,
        .velocity = @splat(0),
        .pitch = 0,
        .key = 0,
        .model = 0,
    };
    switch (std.meta.stringToEnum(enum { back, run, hold, bend, fall, lie }, pose) orelse return body) {
        .back => body.yaw = camera_yaw,
        .run => {
            body.yaw = camera_yaw + 1.9;
            body.velocity = math.aim(body.yaw, 0) * splat(6);
        },
        .hold => body.holds_bar = true,
        .bend => {
            body.holds_bar = true;
            body.bent = 1;
        },
        .fall => body.grounded = false,
        .lie => body.lying = 1,
    }
    return body;
}

fn holdStick(s: *Shared, body: *memory.DrawBody) void {
    const ahead = math.aim(body.yaw, 0);
    const right = math.cross(ahead, .{ 0, 1, 0 });
    const begin = @as(V3, body.feet) + V3{ 0, 1.41 - 0.6 * body.bent, 0 } + right * splat(0.13);
    body.bar = begin;
    body.right_hand = 0.22;
    body.left_hand = 0.5;
    s.box(begin + ahead * splat(0.45), .{ 0.04, 0.06, 0.9 }, body.yaw, 0, .{ 0.25, 0.13, 0.06 });
}
