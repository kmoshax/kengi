//! Snapshots written as what changed: a number of equal bytes, a number of different ones, then those, and so on.
const std = @import("std");
const hot = @import("hot");

/// A gap shorter than this costs more to skip than to send.
const shortest_gap = 3;

/// Without `old`, everything was zero. `out` must have room for the worst case, which is a little more than `new`.
pub const difference = hot.function("network.difference", differenceNow);

fn differenceNow(out: []u8, new: []const u8, old: ?[]const u8) []u8 {
    var len: usize = 0;
    var at: usize = 0;
    while (at < new.len) {
        const first_equal = at;
        while (at < new.len and new[at] == before(old, at)) at += 1;

        const first_different = at;
        var end = at;
        while (at < new.len and at - end < shortest_gap) : (at += 1) {
            if (new[at] != before(old, at)) end = at + 1;
        }
        at = end;

        const changed = new[first_different..end];
        len += putNumber(out[len..], first_different - first_equal);
        len += putNumber(out[len..], changed.len);
        @memcpy(out[len..][0..changed.len], changed);
        len += changed.len;
    }
    return out[0..len];
}

fn before(old: ?[]const u8, at: usize) u8 {
    return if (old) |bytes| bytes[at] else 0;
}

pub fn apply(out: []u8, data: []const u8, old: ?[]const u8) !void {
    if (old) |bytes| @memcpy(out, bytes) else @memset(out, 0);

    var rest = data;
    var at: usize = 0;
    while (at < out.len) {
        at += try takeNumber(&rest);
        const changed = try takeNumber(&rest);
        if (at > out.len or changed > out.len - at or changed > rest.len) return error.BadPacket;

        @memcpy(out[at..][0..changed], rest[0..changed]);
        rest = rest[changed..];
        at += changed;
    }
}

/// Seven bits in each byte. The eighth says that more follow.
fn putNumber(out: []u8, value: usize) usize {
    var left = value;
    var len: usize = 0;
    while (left >= 128) : (len += 1) {
        out[len] = @intCast(left & 127 | 128);
        left >>= 7;
    }
    out[len] = @intCast(left);
    return len + 1;
}

fn takeNumber(rest: *[]const u8) !usize {
    const longest = 3;
    var value: usize = 0;
    for (0..longest) |i| {
        if (rest.len == 0) return error.BadPacket;
        const byte = rest.*[0];
        rest.* = rest.*[1..];
        value |= @as(usize, byte & 127) << @intCast(7 * i);
        if (byte < 128) return value;
    }
    return error.BadPacket;
}
