//! What is in a packet: numbers in a fixed order, and snapshots written as what changed.
const std = @import("std");
const Input = @import("shared").memory.Input;

/// The first bytes of every packet.
const magic = 0x31474e4b;
/// Small enough to cross every network in one piece.
pub const size = 1200;
/// Room for a packet and a little more, so that writing never has to look whether it fits.
pub const most = size + 64;
/// What a snapshot carries in each packet, after its own numbers.
pub const room = size - 44;

pub const Kind = enum(u8) { hello, welcome, refused, input, snapshot, bye, blocks };

pub const Writer = struct {
    buffer: [most]u8 = undefined,
    len: usize = 0,
    pub fn start(kind: Kind) Writer {
        var w: Writer = .{};
        w.put(u32, magic);
        w.put(u8, @backingInt(kind));
        return w;
    }
    pub fn put(w: *Writer, comptime T: type, v: T) void {
        std.mem.writeInt(T, w.buffer[w.len..][0..@sizeOf(T)], v, .little);
        w.len += @sizeOf(T);
    }
    pub fn bytes(w: *Writer, b: []const u8) void {
        @memcpy(w.buffer[w.len..][0..b.len], b);
        w.len += b.len;
    }
    pub fn done(w: *const Writer) []const u8 {
        return w.buffer[0..w.len];
    }
};
pub const Reader = struct {
    data: []const u8,
    at: usize = 0,
    pub fn take(r: *Reader, comptime T: type) !T {
        if (r.data.len - r.at < @sizeOf(T)) return error.BadPacket;
        defer r.at += @sizeOf(T);
        return std.mem.readInt(T, r.data[r.at..][0..@sizeOf(T)], .little);
    }
    pub fn rest(r: *Reader) []const u8 {
        return r.data[r.at..];
    }
    pub fn open(data: []const u8) !struct { Kind, Reader } {
        var r: Reader = .{ .data = data };
        if (try r.take(u32) != magic) return error.BadPacket;
        const kind = std.enums.fromInt(Kind, try r.take(u8)) orelse return error.BadPacket;
        return .{ kind, r };
    }
};

const Keys = packed struct(u8) { jump: bool, crouch: bool, fire: bool, reload: bool, use: bool, unused: u3 = 0 };

pub fn putInput(w: *Writer, i: Input) void {
    for (i.move) |m| w.put(i8, @intFromFloat(std.math.clamp(m, -1, 1) * 127));
    w.put(u32, @bitCast(i.yaw));
    w.put(u32, @bitCast(i.pitch));
    w.put(u8, @bitCast(Keys{ .jump = i.jump, .crouch = i.crouch, .fire = i.fire, .reload = i.reload, .use = i.use }));
    w.put(u8, @intFromFloat(std.math.clamp(i.pick, 0, 8)));
    w.put(u32, i.seen);
}
pub fn takeInput(r: *Reader) !Input {
    var i: Input = .{};
    for (&i.move) |*m| m.* = std.math.clamp(@as(f32, @floatFromInt(try r.take(i8))) / 127, -1, 1);
    i.yaw = @bitCast(try r.take(u32));
    i.pitch = @bitCast(try r.take(u32));
    if (!std.math.isFinite(i.yaw) or !std.math.isFinite(i.pitch) or @abs(i.yaw) > 1e6) return error.BadPacket;
    const keys: Keys = @bitCast(try r.take(u8));
    i.jump = keys.jump;
    i.crouch = keys.crouch;
    i.fire = keys.fire;
    i.reload = keys.reload;
    i.use = keys.use;
    i.pick = @floatFromInt(@min(8, try r.take(u8)));
    i.seen = try r.take(u32);
    return i;
}
/// The exact values the server will use, so that prediction does not differ by rounding.
pub fn asSent(i: Input) Input {
    var w: Writer = .{};
    putInput(&w, i);
    var r: Reader = .{ .data = w.done() };
    return takeInput(&r) catch .{};
}

/// Writes how `new` differs from `old`: a number of equal bytes, a number of different ones, then those.
pub fn difference(out: []u8, new: []const u8, old: ?[]const u8) []u8 {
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
pub fn apply(out: []u8, data: []const u8, old: ?[]const u8) !void {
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
