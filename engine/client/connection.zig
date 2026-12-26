//! A player's computer: runs its own player ahead of the server, and draws everyone else a little in the past.
const std = @import("std");
const bridge = @import("bridge");
const Input = @import("input").Input;
const net = @import("network");
const packet = net.packet;
const difference = @import("difference");
const Host = @import("host").Host;
const Address = net.Address;
const Wire = net.Wire;
const Writer = packet.Writer;
const Reader = packet.Reader;
const Assembly = @import("assembly.zig").Assembly;
const PredictionError = @import("prediction_error.zig").PredictionError;

pub const Client = struct {
    gpa: std.mem.Allocator,
    host: *Host,
    wire: Wire,
    server: Address,
    who: u64,
    /// Whether we take part, or only look at the match.
    plays: bool = true,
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
    receipt: difference.Receipt = .{},
    /// How often we began to know nothing of the world.
    forgotten: u8 = 0,
    assembly: Assembly,
    book: *difference.Book,
    /// Whether we have everything that was there when we came. Only then does the world begin for us.
    knows_all: bool = false,
    /// The last tick at which we know how our own player was. What we know of others is in `Knowledge`.
    newest: u32 = 0,

    /// The server tick at which others are drawn now, moving smoothly.
    showing: f64 = 0,
    /// Is taken for it in the next picture, when a match is played again.
    has_to_show: ?f64 = null,
    prediction_error: PredictionError = .{},

    const Early = struct { number: ?u32, change: bridge.Change };

    /// `who` is always the same for one person, so that a server knows them when they come again.
    pub fn init(gpa: std.mem.Allocator, host: *Host, clock: net.Clock, who: u64) !Client {
        host.shared.dt = net.step;
        host.call(.start);
        host.shared.knowledge.forget(host.shared.layout);
        const any_that_is_free = 0;
        const early = try gpa.alloc(Early, net.changes_ahead);
        @memset(early, .{ .number = null, .change = undefined });
        return .{
            .gpa = gpa,
            .host = host,
            .wire = try .init(gpa, clock, .{ .ip4 = .unspecified(any_that_is_free) }),
            .server = undefined,
            .who = who,
            .early = early,
            .assembly = try .init(gpa),
            .book = try .init(gpa),
            .heard = clock.now(),
        };
    }

    pub fn deinit(self: *Client) void {
        self.sayGoodbye();
        self.wire.deinit();
        self.assembly.free(self.gpa);
        self.gpa.destroy(self.book);
        self.gpa.free(self.early);
    }

    /// Asks the server for a place again. The host has the level by now, and nothing of the old match counts any more.
    pub fn beginAgain(self: *Client) void {
        self.host.call(.start);
        @memset(self.early, .{ .number = null, .change = undefined });
        self.host.shared.knowledge.forget(self.host.shared.layout);
        self.* = .{
            .gpa = self.gpa,
            .host = self.host,
            .wire = self.wire,
            .server = self.server,
            .who = self.who,
            .early = self.early,
            .assembly = .{ .bytes = self.assembly.bytes },
            .book = self.book,
            .prediction_error = .{ .measures = self.prediction_error.measures },
            .heard = self.wire.clock.now(),
        };
    }

    /// Nobody has heard from this one yet, but it has as much time from now on as any other.
    pub fn expect(self: *Client, server: Address, plays: bool) void {
        self.server = server;
        self.plays = plays;
        self.heard = self.wire.clock.now();
    }

    /// So that the server need not wait for us any more.
    pub fn sayGoodbye(self: *Client) void {
        if (self.state != .playing) return;
        const pretended = .{ self.wire.delay, self.wire.loss };
        defer self.wire.delay, self.wire.loss = pretended;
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
        writer.put(u64, self.who);
        writer.put(u8, @intFromBool(self.plays));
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
            .world => if (self.state == .playing) try self.takeWorld(&reader),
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

    /// Something of how the world was after a tick. It can come in any order.
    fn takeWorld(self: *Client, reader: *Reader) !void {
        const shared = self.host.shared;
        if (shared.knowledge.layout != shared.layout) self.forget();

        const heading: packet.Heading = try .read(reader);
        // While code is changing, the server and we may differ for a moment. Wait until both have the new code.
        if (heading.stamp != net.stampOf(shared, self.token)) return;
        const is_long_gone = heading.tick +| bridge.rows.Knowledge.reach < self.newest;
        if (is_long_gone or self.receipt.has(heading.number)) return;
        const message = self.assembly.add(heading.number, heading.part, heading.part_count, reader.rest()) orelse return;

        const arrival: difference.Arrival = .{ .tick = heading.tick, .me = self.slot, .showing = @intFromFloat(@max(0, self.showing)) };
        const is_first = try difference.read(message, arrival, &shared.sorts, &shared.knowledge, self.book);
        self.receipt.add(heading.number);
        self.knows_all = self.knows_all or heading.knows_all == 1;
        if (!self.knows_all or !is_first or heading.tick <= self.newest) return;

        const begins = self.newest == 0;
        self.newest = heading.tick;
        if (begins) self.showing = self.goal();
        self.acknowledged = @min(heading.used_input, self.newest_input);
        self.in_line += (@as(f32, @floatFromInt(heading.in_line)) - self.in_line) * 0.1;
        self.correct();
    }

    fn forget(self: *Client) void {
        self.host.shared.knowledge.forget(self.host.shared.layout);
        self.receipt = .{};
        self.forgotten +%= 1;
        self.knows_all = false;
    }

    /// Goes back to how the server says that our own player was, then plays our inputs again that it had not seen yet.
    fn correct(self: *Client) void {
        self.prediction_error.begin(self.host);

        self.host.shared.tick = self.newest;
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
        if (self.state != .playing) return;
        // The server has to hear what has arrived, or it says nothing more.
        if (self.newest == 0) return self.sendInputs();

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
        writer.put(u32, self.receipt.newest);
        writer.put(u64, self.receipt.earlier);
        writer.put(u8, self.forgotten);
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

        const shared = self.host.shared;
        shared.showing = @max(0, self.showing);
        shared.clock = self.showing / net.rate;
        shared.clock_ahead = net.clockAt(self.tickOf(self.newest_input)) - (1 - blend) * net.step;
        shared.blend = blend;
    }

    /// Small differences to where we should be are smoothed out. After a real gap it jumps.
    fn moveOn(self: *Client, dt: f32) void {
        if (self.has_to_show) |moment| {
            self.showing = moment;
            return;
        }
        self.showing += dt * net.rate;
        const off = self.goal() - self.showing;
        if (@abs(off) > 20) self.showing = self.goal() else self.showing += off * @min(1, dt * 2);
    }

    fn goal(self: *const Client) f64 {
        return @as(f64, @floatFromInt(self.newest)) - net.behind;
    }
};
