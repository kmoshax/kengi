//! Multiplayer over UDP. The server runs the real world. Each player's computer sends only keys and aim, runs its
//! own player ahead without waiting, and corrects itself when the server's answer differs.
//!
//! The engine never looks inside the world: a snapshot is a row of bytes made by the game, and only the bytes
//! that changed since the last snapshot a player confirmed are sent.
const std = @import("std");
const kit = @import("kit");
const bots = @import("bots.zig");
const Host = @import("host.zig").Host;
const Address = std.Io.net.IpAddress;

pub const default_port = 27960;
pub const rate = 60;
pub const step: f32 = 1.0 / @as(f32, rate);
/// Ticks between snapshots.
pub const every = 2;
/// Others are drawn this many ticks in the past, so that one lost snapshot goes unnoticed.
const behind = 6;
const magic = 0x31474e4b;
const packet_size = 1200;
const kept = 64;
const resend = 10;

const Kind = enum(u8) { hello, welcome, refused, input, snapshot, bye, blocks };

// ---- reading and writing packets -------------------------------------------------------------------------

const Writer = struct {
    buffer: [packet_size + 64]u8 = undefined,
    len: usize = 0,
    fn start(kind: Kind) Writer {
        var w: Writer = .{};
        w.put(u32, magic);
        w.put(u8, @backingInt(kind));
        return w;
    }
    fn put(w: *Writer, comptime T: type, v: T) void {
        std.mem.writeInt(T, w.buffer[w.len..][0..@sizeOf(T)], v, .little);
        w.len += @sizeOf(T);
    }
    fn bytes(w: *Writer, b: []const u8) void {
        @memcpy(w.buffer[w.len..][0..b.len], b);
        w.len += b.len;
    }
    fn done(w: *const Writer) []const u8 {
        return w.buffer[0..w.len];
    }
};
const Reader = struct {
    data: []const u8,
    at: usize = 0,
    fn take(r: *Reader, comptime T: type) !T {
        if (r.data.len - r.at < @sizeOf(T)) return error.BadPacket;
        defer r.at += @sizeOf(T);
        return std.mem.readInt(T, r.data[r.at..][0..@sizeOf(T)], .little);
    }
    fn rest(r: *Reader) []const u8 {
        return r.data[r.at..];
    }
    fn open(data: []const u8) !struct { Kind, Reader } {
        var r: Reader = .{ .data = data };
        if (try r.take(u32) != magic) return error.BadPacket;
        const kind = std.enums.fromInt(Kind, try r.take(u8)) orelse return error.BadPacket;
        return .{ kind, r };
    }
};

fn putInput(w: *Writer, i: kit.Input) void {
    for (i.move) |m| w.put(i8, @intFromFloat(std.math.clamp(m, -1, 1) * 127));
    w.put(u32, @bitCast(i.yaw));
    w.put(u32, @bitCast(i.pitch));
    w.put(u8, @as(u8, @intFromBool(i.jump)) | @as(u8, @intFromBool(i.crouch)) << 1 | @as(u8, @intFromBool(i.fire)) << 2 | @as(u8, @intFromBool(i.reload)) << 3 | @as(u8, @intFromBool(i.use)) << 4);
    w.put(u8, @intFromFloat(std.math.clamp(i.pick, 0, 8)));
    w.put(u32, i.seen);
}
fn takeInput(r: *Reader) !kit.Input {
    var i: kit.Input = .{};
    for (&i.move) |*m| m.* = std.math.clamp(@as(f32, @floatFromInt(try r.take(i8))) / 127, -1, 1);
    i.yaw = @bitCast(try r.take(u32));
    i.pitch = @bitCast(try r.take(u32));
    if (!std.math.isFinite(i.yaw) or !std.math.isFinite(i.pitch) or @abs(i.yaw) > 1e6) return error.BadPacket;
    const b = try r.take(u8);
    i.jump = b & 1 != 0;
    i.crouch = b & 2 != 0;
    i.fire = b & 4 != 0;
    i.reload = b & 8 != 0;
    i.use = b & 16 != 0;
    i.pick = @floatFromInt(@min(8, try r.take(u8)));
    i.seen = try r.take(u32);
    return i;
}
/// The exact values the server will use, so that prediction does not differ by rounding.
fn asSent(i: kit.Input) kit.Input {
    var w: Writer = .{};
    putInput(&w, i);
    var r: Reader = .{ .data = w.done() };
    return takeInput(&r) catch .{};
}

/// Writes how `new` differs from `old`: a number of equal bytes, a number of different ones, then those.
fn difference(out: []u8, new: []const u8, old: ?[]const u8) []u8 {
    var len: usize = 0;
    var at: usize = 0;
    while (at < new.len) {
        const same = at;
        while (at < new.len and new[at] == (if (old) |o| o[at] else 0)) at += 1;
        const from = at;
        // A gap shorter than three costs more to skip than to send.
        var end = at;
        while (at < new.len and at - end < 3) : (at += 1) {
            if (new[at] != (if (old) |o| o[at] else 0)) end = at + 1;
        }
        at = end;
        len += number(out[len..], from - same);
        len += number(out[len..], end - from);
        @memcpy(out[len..][0 .. end - from], new[from..end]);
        len += end - from;
    }
    return out[0..len];
}
fn number(out: []u8, value: usize) usize {
    var v = value;
    var n: usize = 0;
    while (v >= 128) : (n += 1) {
        out[n] = @intCast(v & 127 | 128);
        v >>= 7;
    }
    out[n] = @intCast(v);
    return n + 1;
}
fn apply(out: []u8, data: []const u8, old: ?[]const u8) !void {
    if (old) |o| @memcpy(out, o) else @memset(out, 0);
    var r: Reader = .{ .data = data };
    var at: usize = 0;
    while (at < out.len) {
        at += try takeNumber(&r);
        const n = try takeNumber(&r);
        if (at > out.len or n > out.len - at or n > r.data.len - r.at) return error.BadPacket;
        @memcpy(out[at..][0..n], r.data[r.at..][0..n]);
        r.at += n;
        at += n;
    }
}
fn takeNumber(r: *Reader) !usize {
    var v: usize = 0;
    for (0..3) |i| {
        const b = try r.take(u8);
        v |= @as(usize, b & 127) << @intCast(7 * i);
        if (b < 128) return v;
    }
    return error.BadPacket;
}

/// A socket that can pretend to be a bad connection.
pub const Wire = struct {
    io: std.Io,
    socket: std.Io.net.Socket,
    /// One way, in milliseconds. Half of the ping.
    delay: f32 = 0,
    loss: f32 = 0,
    random: std.Random.DefaultPrng = .init(7),
    waiting: std.ArrayList(Late) = .empty,
    gpa: std.mem.Allocator,
    sent: u64 = 0,

    const Late = struct { due: i96, to: Address, len: u16, data: [packet_size + 64]u8 };

    fn init(gpa: std.mem.Allocator, io: std.Io, port: u16) !Wire {
        const any: Address = .{ .ip4 = .unspecified(port) };
        return .{ .gpa = gpa, .io = io, .socket = try any.bind(io, .{ .mode = .dgram }) };
    }
    fn deinit(w: *Wire) void {
        w.socket.close(w.io);
        w.waiting.deinit(w.gpa);
    }
    fn send(w: *Wire, to: Address, data: []const u8) void {
        w.sent += data.len + 28;
        if (w.loss > 0 and w.random.random().float(f32) < w.loss) return;
        // A packet that cannot be sent counts as lost. Everything here copes with that.
        if (w.delay <= 0) return w.socket.send(w.io, &to, data) catch {};
        var late: Late = .{ .due = now(w.io) + @as(i96, @intFromFloat(w.delay * 1e6)), .to = to, .len = @intCast(data.len), .data = undefined };
        @memcpy(late.data[0..data.len], data);
        w.waiting.append(w.gpa, late) catch {};
    }
    fn receive(w: *Wire, buffer: []u8) ?struct { from: Address, data: []const u8 } {
        const time = now(w.io);
        while (w.waiting.items.len > 0 and w.waiting.items[0].due <= time) {
            const l = w.waiting.orderedRemove(0);
            w.socket.send(w.io, &l.to, l.data[0..l.len]) catch {};
        }
        // An error here is about one earlier packet, for example to a player who has left.
        const m = w.socket.receiveTimeout(w.io, buffer, .{ .duration = .{ .raw = .zero, .clock = .awake } }) catch return null;
        return .{ .from = m.from, .data = m.data };
    }
};
pub fn now(io: std.Io) i96 {
    return std.Io.Clock.awake.now(io).nanoseconds;
}

const Ring = struct {
    size: usize = 0,
    layout: u64 = 0,
    bytes: []u8,
    ticks: [kept]u32 = @splat(0),
    fn init(gpa: std.mem.Allocator) !Ring {
        return .{ .bytes = try gpa.alloc(u8, kept * kit.max_message) };
    }
    /// New code may change what is in a snapshot. Older ones are then useless, and the next is sent whole.
    /// Call it after `save`.
    fn follow(r: *Ring, shared: *const kit.Shared) void {
        if (r.layout == shared.layout) return;
        r.* = .{ .bytes = r.bytes, .size = shared.message_len, .layout = shared.layout };
    }
    fn place(r: *Ring, tick: u32) []u8 {
        const i = tick / every % kept;
        r.ticks[i] = tick;
        return r.bytes[i * kit.max_message ..][0..r.size];
    }
    fn find(r: *Ring, tick: u32) ?[]u8 {
        const i = tick / every % kept;
        if (tick == 0 or r.ticks[i] != tick) return null;
        return r.bytes[i * kit.max_message ..][0..r.size];
    }
};

// ---- the server --------------------------------------------------------------------------------------------

pub const Server = struct {
    gpa: std.mem.Allocator,
    host: *Host,
    wire: Wire,
    players: [kit.max_players]Player = @splat(.{}),
    sent: Ring,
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
        inputs: [kept]kit.Input = @splat(.{}),
        numbers: [kept]u32 = @splat(0),
        newest: u32 = 0,
        used_input: u32 = 0,
        last: kit.Input = .{},
        /// How many block changes this player has.
        blocks: u32 = 0,

        fn waiting(p: *const Player) u32 {
            return p.newest -| p.used_input;
        }
    };

    pub fn init(gpa: std.mem.Allocator, host: *Host, port: u16) !Server {
        host.shared.dt = step;
        host.shared.me = kit.max_players;
        host.call(.start);
        var seed: u64 = undefined;
        try host.io.randomSecure(std.mem.asBytes(&seed));
        return .{
            .gpa = gpa,
            .host = host,
            .wire = try .init(gpa, host.io, port),
            .sent = try .init(gpa),
            .scratch = try gpa.alloc(u8, kit.max_message * 2),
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
        for (0..@min(n, kit.max_players)) |i| {
            const slot = kit.max_players - 1 - i;
            s.players[slot] = .{ .used = true, .bot = true };
            s.host.shared.me = @intCast(slot);
            s.host.call(.join);
        }
        s.host.shared.me = kit.max_players;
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
                    s.host.shared.me = kit.max_players;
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
                if (n > resend or n > newest or newest > p.newest +% 10_000) return error.BadPacket;
                for (0..n) |i| {
                    const input = try takeInput(&r);
                    const which = newest - @as(u32, @intCast(i));
                    if (which <= p.used_input) continue;
                    p.inputs[which % kept] = input;
                    p.numbers[which % kept] = which;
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
        s.host.shared.me = kit.max_players;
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
                shared.inputs[i] = bots.wander(@intCast(i), @as(f32, @floatFromInt(s.tick_count)) * step);
                continue;
            }
            if (time - p.heard > 5 * std.time.ns_per_s) {
                s.remove(p);
                continue;
            }
            shared.inputs[i] = nextInput(p);
        }
        shared.tick = s.tick_count;
        shared.clock = @as(f32, @floatFromInt(s.tick_count)) * step;
        shared.dt = step;
        s.host.call(.tick);
        if (s.tick_count % every == 0) s.sendWorld();
    }
    /// Exactly one per tick, whatever arrives, so sending faster does not make anyone move faster.
    fn nextInput(p: *Player) kit.Input {
        // Too many in line only adds delay. Skip to the newest few.
        if (p.waiting() > 12) p.used_input = p.newest - 4;
        if (p.waiting() == 0) return p.last;
        p.used_input += 1;
        const i = p.used_input % kept;
        // Lost for good: keep doing what the player did before.
        if (p.numbers[i] == p.used_input) p.last = p.inputs[i];
        return p.last;
    }

    /// Block changes the player does not have yet, again and again until they say they do.
    fn sendBlocks(s: *Server, p: *const Player) void {
        const shared = s.host.shared;
        const most = (packet_size - 32) / 5;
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
            const base = if (p.confirmed + (kept - 4) * every > s.tick_count) s.sent.find(p.confirmed) else null;
            const data = difference(s.scratch, shared.message[0..shared.message_len], base);
            const room = packet_size - 44;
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

// ---- a player's computer -------------------------------------------------------------------------------------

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

    inputs: [kept * 4]kit.Input = @splat(.{}),
    newest_input: u32 = 0,
    got: Ring,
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
        host.shared.dt = step;
        host.call(.start);
        return .{
            .gpa = gpa,
            .host = host,
            .wire = try .init(gpa, host.io, 0),
            .server = server,
            .got = try .init(gpa),
            .pending = try gpa.alloc(u8, 256 * packet_size),
            .decoded = try gpa.alloc(u8, kit.max_message),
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
                if (cl.slot >= kit.max_players) return error.BadPacket;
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
        const room = packet_size - 44;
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
        try apply(whole, cl.pending[0..cl.parts_size], old);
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
            const off = kit.length(truth - guess);
            cl.worst = @max(cl.worst, off);
            cl.sum += off;
        }
    }
    fn eye(cl: *Client) kit.V3 {
        if (!cl.measure) return @splat(0);
        const blend = cl.host.shared.blend;
        cl.host.shared.blend = 1;
        cl.host.call(.view);
        cl.host.shared.blend = blend;
        return cl.host.shared.camera.position;
    }

    /// One step of our own player. Call it about `rate * pace()` times a second.
    pub fn tick(cl: *Client, wanted: kit.Input) void {
        if (cl.state != .playing or cl.newest == 0) return;
        var input = wanted;
        input.seen = @intFromFloat(@max(0, cl.showing));
        input = asSent(input);
        cl.newest_input += 1;
        cl.inputs[cl.newest_input % cl.inputs.len] = input;
        cl.host.shared.inputs[cl.slot] = input;
        cl.host.shared.dt = step;
        cl.host.call(.predict);

        var w = Writer.start(.input);
        w.put(u8, cl.slot);
        w.put(u32, cl.token);
        w.put(u32, cl.newest);
        w.put(u32, cl.host.shared.change_count);
        w.put(u32, cl.newest_input);
        // Recent inputs are repeated, so one lost packet changes nothing.
        const n = @min(resend, cl.newest_input);
        w.put(u8, @intCast(n));
        for (0..n) |i| putInput(&w, cl.inputs[(cl.newest_input - i) % cl.inputs.len]);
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
        const goal = @as(f64, @floatFromInt(cl.newest)) - behind;
        cl.showing += dt * rate;
        const off = goal - cl.showing;
        // Small differences are smoothed out. After a real gap, jump.
        if (@abs(off) > 20) cl.showing = goal else cl.showing += off * @min(1, dt * 2);

        while (@as(f64, @floatFromInt(cl.shown[1])) < cl.showing) {
            var next = cl.shown[1] + every;
            if (cl.shown[1] == 0 or cl.newest - cl.shown[1] > 40) next = cl.newest - @min(cl.newest, behind);
            next -= next % every;
            const m = while (next <= cl.newest) : (next += every) {
                if (cl.got.find(next)) |m| break m;
            } else break;
            shared.message_len = @intCast(m.len);
            @memcpy(shared.message[0..m.len], m);
            cl.host.call(.show);
            cl.shown = .{ cl.shown[1], next };
        }
        shared.clock = @floatCast(cl.showing * step);
        const from: f64 = @floatFromInt(cl.shown[0]);
        const to: f64 = @floatFromInt(cl.shown[1]);
        shared.blend_others = if (to > from) @floatCast(std.math.clamp((cl.showing - from) / (to - from), 0, 1)) else 1;
        shared.blend = blend;
    }
};
