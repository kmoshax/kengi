//! A player's computer: runs its own player ahead of the server, and draws everyone else a little in the past.
const std = @import("std");
const bridge = @import("bridge");
const Input = @import("input").Input;
const net = @import("network.zig");
const packet = @import("packet.zig");
const wire = @import("wire.zig");
const History = @import("history.zig").History;
const Host = @import("host").Host;
const Address = wire.Address;
const Wire = wire.Wire;
const Writer = packet.Writer;
const Reader = packet.Reader;
const Assembly = @import("assembly.zig").Assembly;
const PredictionError = @import("prediction_error.zig").PredictionError;

pub const Client = struct {
    gpa: std.mem.Allocator,
    host: *Host,
    wire: Wire,
    server: Address,
    state: enum { joining, playing, moved, refused, lost } = .joining,
    /// Where the match goes on, once it has moved.
    level: bridge.File = .{},
    slot: u8 = 0,
    token: u32 = 0,
    heard: i96,
    asked: i96 = 0,

    inputs: [net.kept * 4]Input = @splat(.{}),
    newest_input: u32 = 0,
    acknowledged: u32 = 0,
    /// How many of our inputs the server has in line. Slightly more than one keeps it from ever running out.
    in_line: f32 = 3,

    /// Changes have to be made in order, so those that come before others wait here, each by its number in the ledger.
    early: []Early,
    received: History,
    newest: u32 = 0,
    assembly: Assembly,

    /// The server tick at which others are drawn now, moving smoothly.
    showing: f64 = 0,
    /// Is taken for it in the next picture, when a match is played again.
    has_to_show: ?f64 = null,
    shown: struct { from: u32 = 0, to: u32 = 0 } = .{},
    prediction_error: PredictionError = .{},

    const Early = struct { number: ?u32, change: bridge.Change };

    pub fn init(gpa: std.mem.Allocator, host: *Host, clock: net.Clock) !Client {
        host.shared.dt = net.step;
        host.call(.start);
        const early = try gpa.alloc(Early, net.changes_ahead);
        @memset(early, .{ .number = null, .change = undefined });
        return .{
            .gpa = gpa,
            .host = host,
            .wire = try .init(gpa, clock, 0),
            .server = undefined,
            .early = early,
            .received = try .init(gpa),
            .assembly = try .init(gpa),
            .heard = clock.now(),
        };
    }

    pub fn deinit(self: *Client) void {
        if (self.state == .playing) self.sayGoodbye();
        self.wire.deinit();
        self.assembly.free(self.gpa);
        self.gpa.free(self.received.bytes);
        self.gpa.free(self.early);
    }

    /// Asks the server for a place again. The host has the level by now, and nothing of the old match counts any more.
    pub fn beginAgain(self: *Client) void {
        self.host.call(.start);
        @memset(self.early, .{ .number = null, .change = undefined });
        self.received.forget();
        self.* = .{
            .gpa = self.gpa,
            .host = self.host,
            .wire = self.wire,
            .server = self.server,
            .early = self.early,
            .received = self.received,
            .assembly = .{ .bytes = self.assembly.bytes },
            .prediction_error = .{ .measures = self.prediction_error.measures },
            .heard = self.wire.clock.now(),
        };
    }

    fn sayGoodbye(self: *Client) void {
        self.wire.delay = 0;
        self.wire.loss = 0;
        for (0..3) |_| {
            var writer: Writer = .start(.bye);
            writer.put(u8, self.slot);
            writer.put(u32, self.token);
            self.wire.send(self.server, writer.done());
        }
    }

    pub fn receive(self: *Client) void {
        var buffer: [2048]u8 = undefined;
        for (0..4096) |_| {
            const message = self.wire.receive(&buffer) orelse break;
            if (message.from.eql(&self.server)) self.handle(message.data) catch {};
        }

        const time = self.wire.clock.now();
        // Making the world took a while, and nobody was asked anything yet.
        if (self.asked == 0) self.heard = time;
        if (self.state == .joining and time - self.asked > 200 * std.time.ns_per_ms) {
            self.asked = time;
            self.askToJoin();
        }
        if (self.state != .refused and time - self.heard > 5 * std.time.ns_per_s) self.state = .lost;
    }

    fn askToJoin(self: *Client) void {
        const level = self.host.shared.level.name();
        const padding: [net.hello_size]u8 = @splat(0);
        var writer: Writer = .start(.hello);
        writer.put(u64, net.versionOf(self.host.shared));
        writer.put(u8, @intCast(level.len));
        writer.bytes(level);
        writer.bytes(padding[0..padding.len -| writer.len]);
        self.wire.send(self.server, writer.done());
    }

    fn handle(self: *Client, data: []const u8) !void {
        const kind, var reader = try Reader.open(data);
        self.heard = self.wire.clock.now();
        switch (kind) {
            .welcome => if (self.state == .joining) {
                self.slot = try reader.take(u8);
                self.token = try reader.take(u32);
                if (self.slot >= bridge.max_players) return error.BadPacket;
                self.state = .playing;
                self.host.shared.me = self.slot;
            },
            .refused => {
                std.log.err("the server refused: {s}", .{reader.rest()});
                self.state = .refused;
            },
            .snapshot => if (self.state == .playing) try self.takeSnapshot(&reader),
            .changes => if (self.state == .playing) try self.takeChanges(&reader),
            .moved => {
                const level: bridge.File = try .of(reader.rest());
                const is_late = self.state == .joining and std.mem.eql(u8, level.name(), self.host.shared.level.name());
                if (is_late) return;
                self.level = level;
                self.state = .moved;
            },
            .hello, .input, .bye => return error.BadPacket,
        }
    }

    fn takeChanges(self: *Client, reader: *Reader) !void {
        const ledger = &self.host.shared.ledger;
        const first = try reader.take(u32);
        const amount = reader.rest().len / @sizeOf(bridge.Change);
        for (first..first + amount) |number| {
            const change = try reader.take(u64);
            const is_new = number >= ledger.change_count and number < ledger.change_count + net.changes_ahead;
            if (is_new) self.early[number % net.changes_ahead] = .{ .number = @intCast(number), .change = @bitCast(change) };
        }

        while (true) {
            const next = self.early[ledger.change_count % net.changes_ahead];
            if (next.number != ledger.change_count) return;
            try ledger.add(next.change);
        }
    }

    fn takeSnapshot(self: *Client, reader: *Reader) !void {
        const shared = self.host.shared;
        // While code is changing, the server and we may differ for a moment. Wait until both have the new code.
        if (try reader.take(u32) != @as(u32, @truncate(shared.layout))) return;
        const tick_number = try reader.take(u32);
        const base = try reader.take(u32);
        const used_input = try reader.take(u32);
        const in_line = try reader.take(u8);
        const part = try reader.take(u8);
        const part_count = try reader.take(u8);
        if (tick_number <= self.newest) return;
        const changes = self.assembly.add(tick_number, part, part_count, reader.rest()) orelse return;

        self.received.follow(shared);
        const old = if (base == 0) null else self.received.find(base) orelse return;
        const world = shared.message[0..self.received.size];
        try packet.apply(world, changes, old);
        @memcpy(self.received.place(tick_number), world);
        shared.message_len = @intCast(world.len);

        self.newest = tick_number;
        self.acknowledged = @min(used_input, self.newest_input);
        self.in_line += (@as(f32, @floatFromInt(in_line)) - self.in_line) * 0.1;
        self.correct();
    }

    /// Takes the server's world, then plays our inputs again that it had not seen yet.
    fn correct(self: *Client) void {
        self.prediction_error.begin(self.host);

        self.host.call(.load);
        const most: u32 = self.inputs.len - 1;
        var number = @max(self.acknowledged, self.newest_input -| most);
        while (number < self.newest_input) {
            number += 1;
            self.guess(number);
        }
        self.prediction_error.end(self.host);
        self.host.call(.correct);
    }

    /// One step of our own player. Call it about `rate * pace()` times a second.
    pub fn tick(self: *Client, wanted: Input) void {
        if (self.state != .playing or self.newest == 0) return;
        var input = wanted;
        input.seen = @intFromFloat(@max(0, self.showing));
        input = packet.asSent(input);

        self.newest_input += 1;
        self.inputs[self.newest_input % self.inputs.len] = input;
        self.guess(self.newest_input);
        self.sendInputs();
    }

    /// Does what the server will do with one of our inputs.
    fn guess(self: *Client, number: u32) void {
        const shared = self.host.shared;
        shared.inputs[self.slot] = self.inputs[number % self.inputs.len];
        shared.clock_ahead = net.clockAt(self.tickOf(number));
        self.host.call(.predict);
    }

    /// In which tick of the server the next input will be used.
    pub fn nextTick(self: *const Client) u32 {
        return self.tickOf(self.newest_input + 1);
    }

    /// The server uses one input in each tick, so we know when it will come to this one.
    fn tickOf(self: *const Client, number: u32) u32 {
        return self.newest + (number - self.acknowledged);
    }

    /// Recent ones are repeated, so one lost packet changes nothing.
    fn sendInputs(self: *Client) void {
        const amount = @min(net.resend, self.newest_input);

        var writer: Writer = .start(.input);
        writer.put(u8, self.slot);
        writer.put(u32, self.token);
        writer.put(u32, self.newest);
        writer.put(u32, self.host.shared.ledger.change_count);
        writer.put(u32, self.newest_input);
        writer.put(u8, @intCast(amount));
        for (0..amount) |i| packet.putInput(&writer, self.inputs[(self.newest_input - i) % self.inputs.len]);
        self.wire.send(self.server, writer.done());
    }

    /// Slightly faster or slower than real time, to keep the server's line of our inputs at a good length.
    pub fn pace(self: *const Client) f32 {
        return 1 + std.math.clamp((3 - self.in_line) * 0.01, -0.04, 0.04);
    }

    /// Moves the picture of everyone else forward by `dt` seconds and tells the game what to draw. `blend` is for our own player.
    pub fn show(self: *Client, dt: f32, blend: f32) void {
        if (self.newest == 0) return;
        self.moveOn(dt);
        while (@as(f64, @floatFromInt(self.shown.to)) < self.showing) if (!self.showNext()) break;

        const shared = self.host.shared;
        const from: f64 = @floatFromInt(self.shown.from);
        const to: f64 = @floatFromInt(self.shown.to);
        shared.clock = self.showing / net.rate;
        shared.clock_ahead = net.clockAt(self.tickOf(self.newest_input)) - (1 - blend) * net.step;
        shared.blend = blend;
        shared.blend_others = if (to > from) @floatCast(std.math.clamp((self.showing - from) / (to - from), 0, 1)) else 1;
    }

    /// Small differences to where we should be are smoothed out. After a real gap it jumps.
    fn moveOn(self: *Client, dt: f32) void {
        if (self.has_to_show) |moment| {
            self.showing = moment;
            return;
        }
        const goal = @as(f64, @floatFromInt(self.newest)) - net.behind;
        self.showing += dt * net.rate;

        const off = goal - self.showing;
        if (@abs(off) > 20) self.showing = goal else self.showing += off * @min(1, dt * 2);
    }

    /// Gives the game the next snapshot to move toward. False when it has not arrived yet.
    fn showNext(self: *Client) bool {
        const shared = self.host.shared;
        const far_behind = self.shown.to == 0 or self.newest - self.shown.to > 40;
        var next = if (far_behind) self.newest -| net.behind else self.shown.to + net.every;
        next -= next % net.every;

        const world = while (next <= self.newest) : (next += net.every) {
            if (self.received.find(next)) |found| break found;
        } else return false;

        @memcpy(shared.message[0..world.len], world);
        shared.message_len = @intCast(world.len);
        shared.tick = next;
        self.host.call(.show);
        self.shown = .{ .from = self.shown.to, .to = next };
        return true;
    }
};
