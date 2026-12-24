//! `kengi check`: plays by itself without a window, takes pictures, and reports what is wrong.
const std = @import("std");
const kit = @import("kit");
const net = @import("net.zig");
const png = @import("png.zig");
const bots = @import("bots.zig");
const draw = @import("draw.zig");
const Renderer = draw.Renderer;
const Options = @import("options.zig").Options;
const Expression = @import("body.zig").Expression;
const running = @import("match.zig");
const Match = running.Match;
const Player = running.Player;
const Shaders = running.Shaders;
const seconds = running.seconds;

/// Two real players over a real connection, and any number of bots. Ends with 1 when something is wrong.
pub fn run(gpa: std.mem.Allocator, io: std.Io, o: Options) !u8 {
    var match: Match = undefined;
    try match.start(gpa, io, o);
    var players: [2]Player = undefined;
    for (&players) |*p| {
        try p.start(gpa, io, o);
        p.client.measure = true;
    }
    var shaders: Shaders = .{ .path = o.shaders };
    const code = try shaders.read(gpa, io) orelse return error.NoShaders;
    defer gpa.free(code);
    var r = try Renderer.init(null, o.gpu, o.width, o.height, false, code);
    defer r.deinit();
    if (o.world) |w| try r.setMap(gpa, w);
    try r.setModels(gpa, o.models);
    // Measurements on a strong GPU are compared with each other. A weak one is checked the way it will be played on.
    r.steady = r.gpu.strong;

    const settle: u32 = if (r.gpu.strong) 30 else 120;
    var began = net.now(io);
    var last = began;
    var frames: u32 = 0;
    var gpu_total: f32 = 0;
    var slowest: f32 = 0;
    var walked: [2]f32 = @splat(0);
    var poses = std.mem.splitScalar(u8, o.pose, ',');
    var pose = poses.next().?;
    while (seconds(last - began) < o.seconds) {
        // Every pose but the last gets a second after the start.
        if (poses.peek() != null and seconds(last - began) > o.seconds - @as(f32, @floatFromInt(std.mem.countScalar(u8, poses.rest(), ',') + 1))) {
            const before = net.now(io);
            try photograph(gpa, io, &r, o.picture, pose);
            // Saving a picture does not count as playing.
            began += net.now(io) - before;
            last += net.now(io) - before;
            pose = poses.next().?;
        }
        const time = net.now(io);
        const dt = seconds(time - last);
        last = time;
        for (&players, 0..) |*p, i| {
            const from: kit.V3 = p.host.shared.camera.position;
            p.advance(bots.tour(i, from, seconds(time - began)), dt);
            // Longer than any step is being placed somewhere, not walking.
            const moved = kit.length(@as(kit.V3, p.host.shared.camera.position) - from);
            if (moved < 1) walked[i] += moved;
        }
        if (o.pose.len > 0) if (o.eye) |eye| lineUp(players[0].host.shared, eye, pose);
        try players[0].draw(&r, o.eye, seconds(time - began));
        frames += 1;
        // A weak GPU needs a moment to find the size it can keep up with.
        if (frames > settle) {
            gpu_total += r.gpu_ms;
            slowest = @max(slowest, dt * 1000);
        }
        std.Io.sleep(io, .fromMilliseconds(4), .awake) catch {};
    }
    if (o.picture.len > 0) {
        try photograph(gpa, io, &r, o.picture, if (std.mem.findScalar(u8, o.pose, ',') != null) pose else "");
    }
    var bad = false;
    var out: [2048]u8 = undefined;
    var w: std.Io.Writer = .fixed(&out);
    for (&players, 0..) |*p, i| {
        const cl = &p.client;
        const late = (match.server.tick_count -| cl.newest) / net.every;
        const fine = late < 30 and cl.state == .playing and p.host.crashes == 0 and walked[i] > o.seconds;
        bad = bad or !fine;
        try w.print("player {d}: {t}, walked {d:.0} m, {d} snapshots behind, worst correction {d:.3} m, average {d:.4} m, {d} crashes\n", .{
            i,
            cl.state,
            walked[i],
            late,
            cl.worst,
            cl.sum / @as(f32, @floatFromInt(@max(1, cl.measured))),
            p.host.crashes,
        });
    }
    const ticks = @max(1, match.server.tick_count -| net.rate);
    const n = match.server.count();
    try w.print("server: {d} players, tick {d:.3} ms average, {d:.3} ms worst, {d:.0} kB/s to each player, {d} lost events, {d} crashes, {d} code changes\n", .{
        n,
        seconds(match.total) * 1000 / @as(f32, @floatFromInt(ticks)),
        seconds(match.slowest) * 1000,
        @as(f32, @floatFromInt(match.server.wire.sent)) / 1000 / seconds(last - began) / 2,
        match.host.shared.dropped,
        match.host.crashes,
        match.host.reloads,
    });
    try w.print("drawing: {s}, {d}x{d} drawn at {d}x{d}, GPU {d:.2} ms average, worst gap between pictures {d:.1} ms\n", .{
        std.mem.sliceTo(&r.gpu.name, 0),
        r.width,
        r.height,
        r.drawn[0],
        r.drawn[1],
        gpu_total / @as(f32, @floatFromInt(@max(1, frames -| settle))),
        slowest,
    });
    if (match.host.shared.change_count > 0) {
        // What a player has is always the beginning of what the server has.
        const all = match.host.shared.changes[0..match.host.shared.change_count];
        for (&players, 0..) |*p, i| {
            const have = p.host.shared.changes[0..p.host.shared.change_count];
            const same = have.len <= all.len and have.len + 200 > all.len and std.mem.eql(u8, std.mem.sliceAsBytes(have), std.mem.sliceAsBytes(all[0..@min(have.len, all.len)]));
            bad = bad or !same;
            try w.print("blocks of player {d}: {d} of {d} changes, {s}\n", .{
                i,
                have.len,
                all.len,
                if (same) "the same as the server" else "DIFFERENT from the server",
            });
        }
    }
    for (draw.parts, r.part_ms) |name, ms| try w.print("  {s} {d:.2} ms", .{ name, ms });
    try w.print("   (last picture)\n", .{});
    bad = bad or match.host.crashes > 0 or match.host.shared.dropped > 0;
    try w.print("{s}\n", .{if (bad) "SOMETHING IS WRONG" else "all fine"});
    std.debug.print("{s}", .{w.buffered()});
    for (&players) |*p| p.end();
    match.end();
    return @intFromBool(bad);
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
fn lineUp(s: *kit.Shared, eye: kit.Camera, pose: []const u8) void {
    const is = struct {
        fn is(a: []const u8, b: []const u8) bool {
            return std.mem.eql(u8, a, b);
        }
    }.is;
    const forward = kit.V3{ -@sin(eye.yaw), 0, -@cos(eye.yaw) };
    const right = kit.V3{ -forward[2], 0, forward[0] };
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
            .feet = @as(kit.V3, eye.position) + forward * @as(kit.V3, @splat(near)) + right * @as(kit.V3, @splat(aside)) - kit.V3{ 0, 1.45, 0 },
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
        const ahead = kit.aim(yaw, 0);
        const eyes: f32 = if (is(pose, "crouch")) 1.05 else 1.65;
        const shoulder = @as(kit.V3, b.feet) + kit.V3{ 0, eyes - 0.24, 0 } + kit.cross(ahead, .{ 0, 1, 0 }) * @as(kit.V3, @splat(0.13));
        s.box(shoulder + ahead * @as(kit.V3, @splat(0.45)), .{ 0.04, 0.06, 0.9 }, yaw, 0, .{ 0.25, 0.13, 0.06 });
    }
}
