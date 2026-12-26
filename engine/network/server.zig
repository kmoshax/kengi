//! Runs the real world, takes keys from players, and sends them what changed.
const std = @import("std");
const bridge = @import("bridge");
const Input = @import("input").Input;
const net = @import("network.zig");
const packet = @import("packet.zig");
const wire = @import("wire.zig");
const History = @import("history.zig").History;
const Host = @import("host").Host;
const bots = @import("bots.zig");
const Script = @import("script.zig").Script;
const Seat = @import("script.zig").Seat;
const Address = wire.Address;
const Wire = wire.Wire;
const Writer = packet.Writer;
const Reader = packet.Reader;

/// Silent for so long is gone.
const patience = 5 * std.time.ns_per_s;
pub const changes_in_packet = (packet.size - 32) / @sizeOf(bridge.Change);
/// Nobody is in this place of the world.
const nobody = bridge.max_players;

pub const Server = struct {
    gpa: std.mem.Allocator,
    host: *Host,
    wire: Wire,
    players: [bridge.max_players]Player = @splat(.{}),
    sent: History,
    scratch: []u8,
    /// The match may begin at another time than 0.
    tick_count: u32 = 0,
    random: std.Random.DefaultPrng,
    /// What people press, whatever they send, when a match is played again.
    script: Script = .{},

    pub fn init(gpa: std.mem.Allocator, host: *Host, time: net.Clock, port: u16) !Server {
        host.shared.dt = net.step;
        host.shared.me = nobody;
        host.call(.start);

        var seed: u64 = undefined;
        try host.io.randomSecure(std.mem.asBytes(&seed));
        return .{
            .gpa = gpa,
            .host = host,
            .wire = try .init(gpa, time, port),
            .sent = try .init(gpa),
            .scratch = try gpa.alloc(u8, bridge.max_message * 2),
            .random = .init(seed),
        };
    }

    pub fn deinit(self: *Server) void {
        self.wire.deinit();
        self.gpa.free(self.sent.bytes);
        self.gpa.free(self.scratch);
    }

    pub fn count(self: *const Server) u32 {
        var used: u32 = 0;
        for (self.players) |player| used += @intFromBool(player.used);
        return used;
    }

    /// A new match has to begin, in the level that the host has now. Bots go along, and people come again as soon as they have it.
    pub fn beginAgain(self: *Server) void {
        const shared = self.host.shared;
        self.tick_count = 0;
        shared.tick, shared.clock, shared.leaves_level = .{ 0, 0, 0 };
        self.host.call(.start);
        for (&self.players, 0..) |*player, slot| {
            const is_bot = player.used and player.bot;
            player.* = .{ .used = is_bot, .bot = is_bot };
            if (is_bot) self.callFor(slot, .join);
        }
    }

    /// The match is in the middle of another one that was played before. The people in it find their places again when they come.
    pub fn goOn(self: *Server, tick_count: u32, seats: *const [bridge.max_players]Seat, script: Script) void {
        self.tick_count = tick_count;
        self.host.shared.tick = tick_count;
        self.host.shared.clock = self.clock();
        self.script = script;
        for (&self.players, seats) |*player, seat| player.* = .{
            .used = seat != .free,
            .bot = seat == .bot,
            .is_awaited = seat == .person,
            .heard = self.wire.clock.now(),
        };
    }

    pub fn seatOf(self: *const Server, slot: usize) Seat {
        const player = &self.players[slot];
        if (!player.used) return .free;
        return if (player.bot) .bot else .person;
    }

    /// They take the last places, so that people get the first ones.
    pub fn addBots(self: *Server, wanted: u32) void {
        const seats = self.host.shared.seats;
        for (0..@min(wanted, seats)) |i| {
            const slot = seats - 1 - i;
            self.players[slot] = .{ .used = true, .bot = true };
            self.callFor(slot, .join);
        }
    }

    fn callFor(self: *Server, slot: usize, command: bridge.Command) void {
        self.host.shared.me = @intCast(slot);
        self.host.call(command);
        self.host.shared.me = nobody;
    }

    /// One step of the match. Call it `rate` times a second.
    pub fn tick(self: *Server) void {
        self.receive();
        self.tick_count += 1;
        self.takeInputs();

        const shared = self.host.shared;
        shared.tick = self.tick_count;
        shared.clock = self.clock();
        shared.dt = net.step;
        self.host.call(.tick);
        if (self.tick_count % net.every == 0) self.sendWorld();
    }

    fn clock(self: *const Server) f64 {
        return net.clockAt(self.tick_count);
    }

    fn takeInputs(self: *Server) void {
        const shared = self.host.shared;
        const time = self.wire.clock.now();

        for (&self.players, 0..) |*player, slot| {
            if (!player.used) continue;
            if (player.bot) {
                shared.inputs[slot] = bots.wander(@intCast(slot), @floatCast(self.clock()), shared.asked_keys);
            } else if (time - player.heard > patience) {
                self.remove(slot);
            } else {
                const pressed = player.nextInput();
                shared.inputs[slot] = self.script.at(self.tick_count, slot) orelse pressed;
            }
        }
    }

    fn remove(self: *Server, slot: usize) void {
        self.players[slot].used = false;
        self.callFor(slot, .leave);
    }

    fn receive(self: *Server) void {
        var buffer: [2048]u8 = undefined;
        // Bounded, so a flood of packets cannot stop the match.
        for (0..4096) |_| {
            const message = self.wire.receive(&buffer) orelse return;
            self.handle(message.from, message.data) catch {};
        }
    }

    fn handle(self: *Server, from: Address, data: []const u8) !void {
        const kind, var reader = try Reader.open(data);
        switch (kind) {
            .hello => {
                // As long as our answer, so nobody can use us to flood someone else.
                if (data.len < net.hello_size) return error.BadPacket;
                const version = try reader.take(u64);
                if (!try self.isHere(&reader)) return self.tellLevel(from);
                try self.welcome(from, version);
            },
            .input => {
                // Whoever is unknown was here before the match began again.
                const slot = self.sender(&reader, from) catch return self.tellLevel(from);
                try self.players[slot].read(&reader, self.host.shared.ledger.change_count);
            },
            .bye => self.remove(try self.sender(&reader, from)),
            .welcome, .refused, .snapshot, .changes, .moved => return error.BadPacket,
        }
    }

    fn welcome(self: *Server, from: Address, version: u64) !void {
        if (version != net.versionOf(self.host.shared)) return self.refuse(from, "a different version of the game");
        const slot = self.placeOf(from) orelse self.awaitedPlace() orelse self.freePlace() orelse self.placeOfBot() orelse return self.refuse(from, "the server is full");

        const player = &self.players[slot];
        if (!player.used) {
            player.* = .{ .used = true, .address = from, .token = self.random.random().int(u32) };
            self.callFor(slot, .join);
        }
        if (player.is_awaited) player.* = .{ .used = true, .address = from, .token = self.random.random().int(u32) };
        player.heard = self.wire.clock.now();

        var writer: Writer = .start(.welcome);
        writer.put(u8, @intCast(slot));
        writer.put(u32, player.token);
        writer.put(u32, self.tick_count);
        self.wire.send(from, writer.done());
    }

    /// Whether somebody has the level that is played.
    fn isHere(self: *const Server, reader: *Reader) !bool {
        const length = try reader.take(u8);
        const name = reader.rest();
        if (length > name.len) return error.BadPacket;
        return std.mem.eql(u8, name[0..length], self.host.shared.level.name());
    }

    fn tellLevel(self: *Server, to: Address) void {
        var writer: Writer = .start(.moved);
        writer.bytes(self.host.shared.level.name());
        self.wire.send(to, writer.done());
    }

    fn refuse(self: *Server, to: Address, why: []const u8) void {
        var writer: Writer = .start(.refused);
        writer.bytes(why);
        self.wire.send(to, writer.done());
    }

    fn placeOf(self: *const Server, address: Address) ?usize {
        for (self.players, 0..) |player, slot| {
            if (player.isHere() and player.address.eql(&address)) return slot;
        }
        return null;
    }

    fn awaitedPlace(self: *const Server) ?usize {
        for (self.players, 0..) |player, slot| if (player.is_awaited) return slot;
        return null;
    }

    fn freePlace(self: *const Server) ?usize {
        for (self.players[0..self.host.shared.seats], 0..) |player, slot| if (!player.used) return slot;
        return null;
    }

    /// Bots make room for people.
    fn placeOfBot(self: *Server) ?usize {
        for (self.players[0..self.host.shared.seats], 0..) |player, slot| if (player.bot) {
            self.remove(slot);
            return slot;
        };
        return null;
    }

    /// The place of whoever sent this, when the token shows that it is really them.
    fn sender(self: *Server, reader: *Reader, from: Address) !usize {
        const slot = try reader.take(u8);
        const token = try reader.take(u32);
        if (slot >= self.players.len) return error.BadPacket;

        const player = &self.players[slot];
        if (!player.isHere() or token != player.token or !player.address.eql(&from)) return error.BadPacket;
        player.heard = self.wire.clock.now();
        return slot;
    }

    fn sendWorld(self: *Server) void {
        if (self.host.broken) return;

        const shared = self.host.shared;
        const world = shared.kept[0..shared.kept_len];
        self.sent.follow(shared);
        @memcpy(self.sent.place(self.tick_count), world);

        for (&self.players) |*player| {
            if (!player.isHere()) continue;
            self.sendChanges(player);
            self.sendSnapshot(player, world);
        }
    }

    /// The next changes of the ledger that the player does not have yet, round and round until they say that they do. So nobody has to
    /// find out what was lost on the way.
    fn sendChanges(self: *Server, player: *Player) void {
        const packets_at_once = 8;
        const ledger = &self.host.shared.ledger;
        const end = @min(ledger.change_count, player.changes + net.changes_ahead);
        if (player.next_change < player.changes or player.next_change >= end) player.next_change = player.changes;

        for (0..packets_at_once) |_| {
            const amount = @min(changes_in_packet, end - player.next_change);
            if (amount == 0) return;

            var writer: Writer = .start(.changes);
            writer.put(u32, player.next_change);
            for (ledger.changes[player.next_change..][0..amount]) |change| writer.put(u64, @bitCast(change));
            self.wire.send(player.address, writer.done());
            player.next_change += amount;
        }
    }

    /// What changed since the last snapshot that the player confirmed, or everything when that one is long gone.
    fn sendSnapshot(self: *Server, player: *const Player, world: []const u8) void {
        const remembered = player.confirmed + (net.kept - 4) * net.every > self.tick_count;
        const base = if (remembered) self.sent.find(player.confirmed) else null;
        const data = packet.difference(self.scratch, world, base);
        const part_count = @max(1, (data.len + packet.room - 1) / packet.room);
        if (part_count > std.math.maxInt(u8)) return;

        for (0..part_count) |part| {
            var writer: Writer = .start(.snapshot);
            writer.put(u32, @truncate(self.host.shared.layout));
            writer.put(u32, self.tick_count);
            writer.put(u32, if (base != null) player.confirmed else 0);
            writer.put(u32, player.used_input);
            writer.put(u8, @intCast(@min(255, player.waiting())));
            writer.put(u8, @intCast(part));
            writer.put(u8, @intCast(part_count));
            writer.bytes(data[part * packet.room .. @min(data.len, (part + 1) * packet.room)]);
            self.wire.send(player.address, writer.done());
        }
    }
};

const Player = struct {
    used: bool = false,
    bot: bool = false,
    /// Somebody plays here, but has not come yet.
    is_awaited: bool = false,
    address: Address = undefined,
    token: u32 = 0,
    heard: i96 = 0,
    /// The newest snapshot this player confirmed.
    confirmed: u32 = 0,
    /// How many changes of the ledger this player has, and which one is sent next.
    changes: u32 = 0,
    next_change: u32 = 0,

    inputs: [net.kept]Input = @splat(.{}),
    /// Which input is in each place.
    numbers: [net.kept]u32 = @splat(0),
    newest_input: u32 = 0,
    used_input: u32 = 0,
    last: Input = .{},
    /// How often what the player did could not be used, because it came too late, or too much came at once.
    missed: u32 = 0,

    /// Whether a person sits here who can be spoken to.
    fn isHere(self: *const Player) bool {
        return self.used and !self.bot and !self.is_awaited;
    }

    fn waiting(self: *const Player) u32 {
        return self.newest_input -| self.used_input;
    }

    fn read(self: *Player, reader: *Reader, change_count: u32) !void {
        self.confirmed = @max(self.confirmed, try reader.take(u32));
        self.changes = @min(try reader.take(u32), change_count);
        const newest = try reader.take(u32);
        const amount = try reader.take(u8);
        const impossible = newest > self.newest_input +% 10_000;
        if (amount > net.resend or amount > newest or impossible) return error.BadPacket;

        for (0..amount) |i| {
            const input = try packet.takeInput(reader);
            const number = newest - @as(u32, @intCast(i));
            if (number <= self.used_input) continue;
            self.inputs[number % net.kept] = input;
            self.numbers[number % net.kept] = number;
        }
        self.newest_input = @max(self.newest_input, newest);
    }

    /// Exactly one per tick, whatever arrives, so sending faster does not make anyone move faster.
    fn nextInput(self: *Player) Input {
        // Too many in line only adds delay. Skip to the newest few.
        const most = 12;
        const enough = 4;
        if (self.waiting() > most) {
            self.missed += self.waiting() - enough;
            self.used_input = self.newest_input - enough;
        }
        if (self.waiting() == 0) {
            if (self.newest_input > 0) self.missed += 1;
            return self.last;
        }

        self.used_input += 1;
        const place = self.used_input % net.kept;
        const arrived = self.numbers[place] == self.used_input;
        if (arrived) self.last = self.inputs[place] else self.missed += 1;
        // Keys stay down when nothing new is known, but the wheel does not go on.
        defer self.last.wheel = 0;
        return self.last;
    }
};
