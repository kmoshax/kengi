//! Runs the real world, takes keys from players, and sends them what changed.
const std = @import("std");
const memory = @import("bridge");
const Input = @import("input").Input;
const net = @import("network.zig");
const packet = @import("packet.zig");
const Address = @import("wire.zig").Address;
const Wire = @import("wire.zig").Wire;
const now = @import("wire.zig").now;
const History = @import("history.zig").History;
const Host = @import("host").Host;
const bots = @import("bots.zig");
const Writer = packet.Writer;
const Reader = packet.Reader;

pub const Server = struct {
    gpa: std.mem.Allocator,
    host: *Host,
    wire: Wire,
    players: [memory.max_players]Player = @splat(.{}),
    sent: History,
    scratch: []u8,
    tick_count: u32 = 0,
    random: std.Random.DefaultPrng,

    const Player = struct {
        used: bool = false,
        bot: bool = false,
        address: Address = undefined,
        token: u32 = 0,
        heard: i96 = 0,
        /// The newest snapshot this player confirmed.
        confirmed: u32 = 0,
        inputs: [net.kept]Input = @splat(.{}),
        numbers: [net.kept]u32 = @splat(0),
        newest: u32 = 0,
        used_input: u32 = 0,
        last: Input = .{},
        /// How many block changes this player has.
        blocks: u32 = 0,

        fn waiting(p: *const Player) u32 {
            return p.newest -| p.used_input;
        }
    };

    pub fn init(gpa: std.mem.Allocator, host: *Host, port: u16) !Server {
        host.shared.dt = net.step;
        host.shared.me = memory.max_players;
        host.call(.start);
        var seed: u64 = undefined;
        try host.io.randomSecure(std.mem.asBytes(&seed));
        return .{
            .gpa = gpa,
            .host = host,
            .wire = try .init(gpa, host.io, port),
            .sent = try .init(gpa),
            .scratch = try gpa.alloc(u8, memory.max_message * 2),
            .random = .init(seed),
        };
    }
    pub fn deinit(s: *Server) void {
        s.wire.deinit();
        s.gpa.free(s.sent.bytes);
        s.gpa.free(s.scratch);
    }
    pub fn count(s: *const Server) u32 {
        var n: u32 = 0;
        for (s.players) |p| n += @intFromBool(p.used);
        return n;
    }

    pub fn addBots(s: *Server, n: u32) void {
        // From the last place backwards, so people get the first ones.
        for (0..@min(n, memory.max_players)) |i| {
            const slot = memory.max_players - 1 - i;
            s.players[slot] = .{ .used = true, .bot = true };
            s.host.shared.me = @intCast(slot);
            s.host.call(.join);
        }
        s.host.shared.me = memory.max_players;
    }

    fn receive(s: *Server) void {
        var buffer: [2048]u8 = undefined;
        // Bounded, so a flood of packets cannot stop the match.
        for (0..4096) |_| {
            const m = s.wire.receive(&buffer) orelse return;
            s.handle(m.from, m.data) catch {};
        }
    }
    fn handle(s: *Server, from: Address, data: []const u8) !void {
        const kind, var r = try Reader.open(data);
        switch (kind) {
            .hello => {
                // As long as our answer, so nobody can use us to flood someone else.
                if (data.len < 64) return error.BadPacket;
                if (try r.take(u64) != s.host.shared.layout ^ s.host.shared.grid_hash) return s.refuse(from, "a different version of the game");
                const slot = for (s.players, 0..) |p, i| {
                    if (p.used and !p.bot and p.address.eql(&from)) break i;
                } else for (s.players, 0..) |p, i| {
                    if (!p.used) break i;
                } else return s.refuse(from, "the server is full");
                const p = &s.players[slot];
                if (!p.used) {
                    p.* = .{ .used = true, .address = from, .token = s.random.random().int(u32) };
                    s.host.shared.me = @intCast(slot);
                    s.host.call(.join);
                    s.host.shared.me = memory.max_players;
                }
                p.heard = now(s.wire.io);
                var w = Writer.start(.welcome);
                w.put(u8, @intCast(slot));
                w.put(u32, p.token);
                w.put(u32, s.tick_count);
                s.wire.send(from, w.done());
            },
            .input => {
                const p = try s.who(&r, from);
                p.confirmed = @max(p.confirmed, try r.take(u32));
                p.blocks = @min(try r.take(u32), s.host.shared.change_count);
                const newest = try r.take(u32);
                const n = try r.take(u8);
                // Far ahead of anything we asked for cannot be a real player.
                if (n > net.resend or n > newest or newest > p.newest +% 10_000) return error.BadPacket;
                for (0..n) |i| {
                    const input = try packet.takeInput(&r);
                    const which = newest - @as(u32, @intCast(i));
                    if (which <= p.used_input) continue;
                    p.inputs[which % net.kept] = input;
                    p.numbers[which % net.kept] = which;
                }
                p.newest = @max(p.newest, newest);
            },
            .bye => s.remove(try s.who(&r, from)),
            else => return error.BadPacket,
        }
    }
    fn who(s: *Server, r: *Reader, from: Address) !*Player {
        const slot = try r.take(u8);
        if (slot >= s.players.len) return error.BadPacket;
        const p = &s.players[slot];
        if (!p.used or p.bot or try r.take(u32) != p.token or !p.address.eql(&from)) return error.BadPacket;
        p.heard = now(s.wire.io);
        return p;
    }
    fn refuse(s: *Server, to: Address, why: []const u8) void {
        var w = Writer.start(.refused);
        w.bytes(why);
        s.wire.send(to, w.done());
    }
    fn remove(s: *Server, p: *Player) void {
        p.used = false;
        s.host.shared.me = @intCast((@intFromPtr(p) - @intFromPtr(&s.players)) / @sizeOf(Player));
        s.host.call(.leave);
        s.host.shared.me = memory.max_players;
    }

    /// One step of the match. Call it `rate` times a second.
    pub fn tick(s: *Server) void {
        const shared = s.host.shared;
        s.receive();
        const time = now(s.wire.io);
        s.tick_count += 1;
        for (&s.players, 0..) |*p, i| {
            if (!p.used) continue;
            if (p.bot) {
                shared.inputs[i] = bots.wander(@intCast(i), @as(f32, @floatFromInt(s.tick_count)) * net.step, shared.button_count);
                continue;
            }
            if (time - p.heard > 5 * std.time.ns_per_s) {
                s.remove(p);
                continue;
            }
            shared.inputs[i] = nextInput(p);
        }
        shared.tick = s.tick_count;
        shared.clock = @as(f32, @floatFromInt(s.tick_count)) * net.step;
        shared.dt = net.step;
        s.host.call(.tick);
        if (s.tick_count % net.every == 0) s.sendWorld();
    }
    /// Exactly one per tick, whatever arrives, so sending faster does not make anyone move faster.
    fn nextInput(p: *Player) Input {
        // Too many in line only adds delay. Skip to the newest few.
        if (p.waiting() > 12) p.used_input = p.newest - 4;
        if (p.waiting() == 0) return p.last;
        p.used_input += 1;
        const i = p.used_input % net.kept;
        // Lost for good: keep doing what the player did before.
        if (p.numbers[i] == p.used_input) p.last = p.inputs[i];
        return p.last;
    }

    /// Block changes the player does not have yet, again and again until they say they do.
    fn sendBlocks(s: *Server, p: *const Player) void {
        const shared = s.host.shared;
        const most = (packet.size - 32) / 5;
        var at = p.blocks;
        for (0..4) |_| {
            if (at >= shared.change_count) return;
            const n = @min(most, shared.change_count - at);
            var w = Writer.start(.blocks);
            w.put(u32, at);
            w.put(u16, @intCast(n));
            for (shared.changes[at..][0..n]) |x| {
                w.put(u32, x.cell);
                w.put(u8, x.now);
            }
            s.wire.send(p.address, w.done());
            at += n;
        }
    }
    fn sendWorld(s: *Server) void {
        if (s.host.broken) return;
        s.host.call(.save);
        const shared = s.host.shared;
        s.sent.follow(shared);
        @memcpy(s.sent.place(s.tick_count), shared.message[0..shared.message_len]);
        for (&s.players) |*p| {
            if (!p.used or p.bot) continue;
            const base = if (p.confirmed + (net.kept - 4) * net.every > s.tick_count) s.sent.find(p.confirmed) else null;
            const data = packet.difference(s.scratch, shared.message[0..shared.message_len], base);
            const room = packet.room;
            const parts = @max(1, std.math.divCeil(usize, data.len, room) catch unreachable);
            s.sendBlocks(p);
            if (parts > 255) continue;
            for (0..parts) |i| {
                var w = Writer.start(.snapshot);
                w.put(u32, @truncate(shared.layout));
                w.put(u32, s.tick_count);
                w.put(u32, if (base != null) p.confirmed else 0);
                w.put(u32, p.used_input);
                w.put(u8, @intCast(@min(255, p.waiting())));
                w.put(u8, @intCast(i));
                w.put(u8, @intCast(parts));
                w.bytes(data[i * room .. @min(data.len, (i + 1) * room)]);
                s.wire.send(p.address, w.done());
            }
        }
    }
};
