//! Sends and receives packets.
const std = @import("std");
const packet = @import("packet.zig");
pub const Address = std.Io.net.IpAddress;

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

    const Late = struct { due: i96, to: Address, len: u16, data: [packet.most]u8 };

    pub fn init(gpa: std.mem.Allocator, io: std.Io, port: u16) !Wire {
        const any: Address = .{ .ip4 = .unspecified(port) };
        return .{ .gpa = gpa, .io = io, .socket = try any.bind(io, .{ .mode = .dgram }) };
    }
    pub fn deinit(w: *Wire) void {
        w.socket.close(w.io);
        w.waiting.deinit(w.gpa);
    }
    pub fn send(w: *Wire, to: Address, data: []const u8) void {
        w.sent += data.len + 28;
        if (w.loss > 0 and w.random.random().float(f32) < w.loss) return;
        // A packet that cannot be sent counts as lost. Everything here copes with that.
        if (w.delay <= 0) return w.socket.send(w.io, &to, data) catch {};
        var late: Late = .{ .due = now(w.io) + @as(i96, @intFromFloat(w.delay * 1e6)), .to = to, .len = @intCast(data.len), .data = undefined };
        @memcpy(late.data[0..data.len], data);
        w.waiting.append(w.gpa, late) catch {};
    }
    pub fn receive(w: *Wire, buffer: []u8) ?struct { from: Address, data: []const u8 } {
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
