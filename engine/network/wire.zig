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

    pub fn deinit(self: *Wire) void {
        self.socket.close(self.io);
        self.waiting.deinit(self.gpa);
    }

    pub fn send(self: *Wire, to: Address, data: []const u8) void {
        self.sent += data.len + 28;
        if (self.loss > 0 and self.random.random().float(f32) < self.loss) return;
        // A packet that cannot be sent counts as lost. Everything here copes with that.
        if (self.delay <= 0) return self.socket.send(self.io, &to, data) catch {};

        const delay: i96 = @intFromFloat(self.delay * std.time.ns_per_ms);
        var late: Late = .{ .due = now(self.io) + delay, .to = to, .len = @intCast(data.len), .data = undefined };
        @memcpy(late.data[0..data.len], data);
        self.waiting.append(self.gpa, late) catch {};
    }

    pub fn receive(self: *Wire, buffer: []u8) ?struct { from: Address, data: []const u8 } {
        const time = now(self.io);
        while (self.waiting.items.len > 0 and self.waiting.items[0].due <= time) {
            const late = self.waiting.orderedRemove(0);
            self.socket.send(self.io, &late.to, late.data[0..late.len]) catch {};
        }
        // An error here is about one earlier packet, for example to a player who has left.
        const at_once: std.Io.Timeout = .{ .duration = .{ .raw = .zero, .clock = .awake } };
        const message = self.socket.receiveTimeout(self.io, buffer, at_once) catch return null;
        return .{ .from = message.from, .data = message.data };
    }
};

pub fn now(io: std.Io) i96 {
    return std.Io.Clock.awake.now(io).nanoseconds;
}
