//! A player's computer: runs its own player ahead of the server, and draws everyone else a little in the past.
const std = @import("std");
const math = @import("math");
const memory = @import("bridge");
const Input = @import("input").Input;
const net = @import("network.zig");
const packet = @import("packet.zig");
const Address = @import("wire.zig").Address;
const Wire = @import("wire.zig").Wire;
const now = @import("wire.zig").now;
const History = @import("history.zig").History;
const Host = @import("host").Host;
const Writer = packet.Writer;
const Reader = packet.Reader;

pub const Client = struct {
    gpa: std.mem.Allocator,
    host: *Host,
    wire: Wire,
    server: Address,
    state: enum { joining, playing, refused, lost } = .joining,
    slot: u8 = 0,
    token: u32 = 0,
    heard: i96,
    asked: i96 = 0,

    inputs: [net.kept * 4]Input = @splat(.{}),
    newest_input: u32 = 0,
    got: History,
    newest: u32 = 0,
    parts: [256]bool = @splat(false),
    parts_tick: u32 = 0,
    parts_size: usize = 0,
    parts_got: usize = 0,
    pending: []u8,
    decoded: []u8,

    /// The server tick at which others are drawn now, moving smoothly.
    showing: f64 = 0,
    shown: [2]u32 = .{ 0, 0 },
    /// How many of our inputs the server has in line. Slightly more than one keeps it from ever running out.
    in_line: f32 = 3,
    acknowledged: u32 = 0,
    /// For the automatic check: how far our own player had to be moved when the server's answer arrived.
    measure: bool = false,
    measured: u32 = 0,
    worst: f32 = 0,
    sum: f32 = 0,

    pub fn init(gpa: std.mem.Allocator, host: *Host, server: Address) !Client {
        host.shared.dt = net.step;
        host.call(.start);
        return .{
            .gpa = gpa,
            .host = host,
            .wire = try .init(gpa, host.io, 0),
            .server = server,
            .got = try .init(gpa),
            .pending = try gpa.alloc(u8, 256 * packet.size),
            .decoded = try gpa.alloc(u8, memory.max_message),
            .heard = now(host.io),
        };
    }
    pub fn deinit(cl: *Client) void {
        if (cl.state == .playing) {
            cl.wire.delay = 0;
            cl.wire.loss = 0;
            for (0..3) |_| {
                var w = Writer.start(.bye);
                w.put(u8, cl.slot);
                w.put(u32, cl.token);
                cl.wire.send(cl.server, w.done());
            }
        }
        cl.wire.deinit();
        cl.gpa.free(cl.got.bytes);
        cl.gpa.free(cl.pending);
        cl.gpa.free(cl.decoded);
    }

    pub fn receive(cl: *Client) void {
        var buffer: [2048]u8 = undefined;
        for (0..4096) |_| {
            const m = cl.wire.receive(&buffer) orelse break;
            if (m.from.eql(&cl.server)) cl.handle(m.data) catch {};
        }
        const time = now(cl.wire.io);
        // Making the world took a while, and nobody was asked anything yet.
        if (cl.asked == 0) cl.heard = time;
        if (cl.state == .joining and time - cl.asked > 200 * std.time.ns_per_ms) {
            cl.asked = time;
            var w = Writer.start(.hello);
            w.put(u64, cl.host.shared.layout ^ cl.host.shared.grid_hash);
            w.bytes(&@as([64]u8, @splat(0)));
            cl.wire.send(cl.server, w.done());
        }
        if (time - cl.heard > 5 * std.time.ns_per_s and cl.state != .refused) cl.state = .lost;
    }
    fn handle(cl: *Client, data: []const u8) !void {
        const kind, var r = try Reader.open(data);
        cl.heard = now(cl.wire.io);
        switch (kind) {
            .welcome => if (cl.state == .joining) {
                cl.slot = try r.take(u8);
                cl.token = try r.take(u32);
                if (cl.slot >= memory.max_players) return error.BadPacket;
                cl.state = .playing;
                cl.host.shared.me = cl.slot;
            },
            .refused => {
                std.log.err("the server refused: {s}", .{r.rest()});
                cl.state = .refused;
            },
            .snapshot => if (cl.state == .playing) try cl.snapshot(&r),
            .blocks => if (cl.state == .playing) {
                const shared = cl.host.shared;
                const first = try r.take(u32);
                for (0..try r.take(u16)) |i| {
                    const cell = try r.take(u32);
                    const becomes = try r.take(u8);
                    // They must be done in order, so what comes after a gap waits until it is sent again.
                    if (first + @as(u32, @intCast(i)) == shared.change_count) shared.setCell(cell, becomes);
                }
            },
            else => return error.BadPacket,
        }
    }
    fn snapshot(cl: *Client, r: *Reader) !void {
        // While code is changing, the server and we may differ for a moment. Wait until both have the new code.
        if (try r.take(u32) != @as(u32, @truncate(cl.host.shared.layout))) return;
        const stamp = try r.take(u32);
        const base = try r.take(u32);
        const used = try r.take(u32);
        const in_line = try r.take(u8);
        const part: usize = try r.take(u8);
        const parts: usize = try r.take(u8);
        const data = r.rest();
        const room = packet.room;
        if (stamp <= cl.newest or stamp < cl.parts_tick or part >= parts or data.len > room or (part + 1 < parts and data.len != room)) return;
        if (stamp != cl.parts_tick) {
            cl.parts_tick = stamp;
            cl.parts = @splat(false);
            cl.parts_got = 0;
        }
        if (cl.parts[part]) return;
        cl.parts[part] = true;
        cl.parts_got += 1;
        @memcpy(cl.pending[part * room ..][0..data.len], data);
        if (part + 1 == parts) cl.parts_size = part * room + data.len;
        if (cl.parts_got < parts) return;

        // Everything has arrived. Rebuild it from the snapshot it is based on.
        const shared = cl.host.shared;
        if (cl.got.layout != shared.layout) {
            cl.host.call(.save);
            cl.got.follow(shared);
        }
        const old = if (base == 0) null else cl.got.find(base) orelse return;
        const whole = cl.decoded[0..cl.got.size];
        try packet.apply(whole, cl.pending[0..cl.parts_size], old);
        @memcpy(cl.got.place(stamp), whole);
        cl.newest = stamp;
        cl.acknowledged = @min(used, cl.newest_input);
        cl.in_line += (@as(f32, @floatFromInt(in_line)) - cl.in_line) * 0.1;

        const guess = cl.eye();
        // Take the server's world, then play our inputs it had not seen yet again.
        shared.message_len = @intCast(whole.len);
        @memcpy(shared.message[0..whole.len], whole);
        cl.host.call(.load);
        var n = @max(cl.acknowledged, cl.newest_input -| (cl.inputs.len - 1));
        while (n < cl.newest_input) {
            n += 1;
            shared.inputs[cl.slot] = cl.inputs[n % cl.inputs.len];
            cl.host.call(.predict);
        }
        const truth = cl.eye();
        cl.measured += 1;
        // The first answers place us in the world, which is not a correction.
        if (cl.measured > 30) {
            const off = math.length(truth - guess);
            cl.worst = @max(cl.worst, off);
            cl.sum += off;
        }
    }
    fn eye(cl: *Client) math.V3 {
        if (!cl.measure) return @splat(0);
        const blend = cl.host.shared.blend;
        cl.host.shared.blend = 1;
        cl.host.call(.view);
        cl.host.shared.blend = blend;
        return cl.host.shared.camera.position;
    }

    /// One step of our own player. Call it about `rate * pace()` times a second.
    pub fn tick(cl: *Client, wanted: Input) void {
        if (cl.state != .playing or cl.newest == 0) return;
        var input = wanted;
        input.seen = @intFromFloat(@max(0, cl.showing));
        input = packet.asSent(input);
        cl.newest_input += 1;
        cl.inputs[cl.newest_input % cl.inputs.len] = input;
        cl.host.shared.inputs[cl.slot] = input;
        cl.host.shared.dt = net.step;
        cl.host.call(.predict);

        var w = Writer.start(.input);
        w.put(u8, cl.slot);
        w.put(u32, cl.token);
        w.put(u32, cl.newest);
        w.put(u32, cl.host.shared.change_count);
        w.put(u32, cl.newest_input);
        // Recent inputs are repeated, so one lost packet changes nothing.
        const n = @min(net.resend, cl.newest_input);
        w.put(u8, @intCast(n));
        for (0..n) |i| packet.putInput(&w, cl.inputs[(cl.newest_input - i) % cl.inputs.len]);
        cl.wire.send(cl.server, w.done());
    }
    /// Slightly faster or slower than real time, to keep the server's line of our inputs at a good length.
    pub fn pace(cl: *const Client) f32 {
        return 1 + std.math.clamp((3 - cl.in_line) * 0.01, -0.04, 0.04);
    }

    /// Moves the picture of everyone else forward by `dt` seconds and tells the game what to draw.
    pub fn show(cl: *Client, dt: f32, blend: f32) void {
        const shared = cl.host.shared;
        if (cl.newest == 0) return;
        const goal = @as(f64, @floatFromInt(cl.newest)) - net.behind;
        cl.showing += dt * net.rate;
        const off = goal - cl.showing;
        // Small differences are smoothed out. After a real gap, jump.
        if (@abs(off) > 20) cl.showing = goal else cl.showing += off * @min(1, dt * 2);

        while (@as(f64, @floatFromInt(cl.shown[1])) < cl.showing) {
            var next = cl.shown[1] + net.every;
            if (cl.shown[1] == 0 or cl.newest - cl.shown[1] > 40) next = cl.newest - @min(cl.newest, net.behind);
            next -= next % net.every;
            const m = while (next <= cl.newest) : (next += net.every) {
                if (cl.got.find(next)) |m| break m;
            } else break;
            shared.message_len = @intCast(m.len);
            @memcpy(shared.message[0..m.len], m);
            cl.host.call(.show);
            cl.shown = .{ cl.shown[1], next };
        }
        shared.clock = @floatCast(cl.showing * net.step);
        const from: f64 = @floatFromInt(cl.shown[0]);
        const to: f64 = @floatFromInt(cl.shown[1]);
        shared.blend_others = if (to > from) @floatCast(std.math.clamp((cl.showing - from) / (to - from), 0, 1)) else 1;
        shared.blend = blend;
    }
};
