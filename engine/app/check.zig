//! `kengi check`: plays by itself without a window, takes pictures, and reports what is wrong.
const std = @import("std");
const net = @import("net");
const draw = @import("draw");
const math = @import("shared").math;
const memory = @import("shared").memory;
const Expression = @import("shared").pack.Expression;
const png = @import("png.zig");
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
            p.advance(net.bots.tour(i, from, seconds(time - began)), dt);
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
    const is = struct {
        fn is(a: []const u8, b: []const u8) bool {
            return std.mem.eql(u8, a, b);
        }
    }.is;
    const forward = V3{ -@sin(eye.yaw), 0, -@cos(eye.yaw) };
    const right = V3{ -forward[2], 0, forward[0] };
    const mood = std.meta.stringToEnum(Expression, pose);
    const n = s.model_count;
    const near: f32 = if (mood != null) 1.1 else 2.9;
    const gap: f32 = if (mood != null) 0.5 else 1.05;
    s.body_count = n;
    const armed = is(pose, "aim") or is(pose, "crouch");
    for (s.bodies[0..n], 0..) |*b, i| {
        const aside = (@as(f32, @floatFromInt(i)) - @as(f32, @floatFromInt(n - 1)) * 0.5) * gap;
        const yaw = eye.yaw + (if (is(pose, "back") or is(pose, "run")) @as(f32, if (is(pose, "run")) 1.9 else 0) else std.math.pi);
        const fast: f32 = if (is(pose, "run")) 6 else 0;
        b.* = .{
            .feet = @as(V3, eye.position) + forward * splat(near) + right * splat(aside) - V3{ 0, 1.45, 0 },
            .yaw = yaw,
            .velocity = .{ -@sin(yaw) * fast, 0, -@cos(yaw) * fast },
            .pitch = 0,
            .key = 1 << 24 | @as(u32, @intCast(i)),
            .model = @intCast(i),
            .mood = if (mood) |m| @backingInt(m) else 255,
            .grounded = !is(pose, "fall"),
            .crouch = is(pose, "crouch"),
            .dead = is(pose, "dead"),
            .armed = armed,
        };
        if (!armed) continue;
        // Something long, where lang/SPEC.md says the hands are.
        const ahead = math.aim(yaw, 0);
        const eyes: f32 = if (is(pose, "crouch")) 1.05 else 1.65;
        const shoulder = @as(V3, b.feet) + V3{ 0, eyes - 0.24, 0 } + math.cross(ahead, .{ 0, 1, 0 }) * splat(0.13);
        s.box(shoulder + ahead * splat(0.45), .{ 0.04, 0.06, 0.9 }, yaw, 0, .{ 0.25, 0.13, 0.06 });
    }
}
