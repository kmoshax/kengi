//! Sides that lie beside each other and look the same become one: greedy meshing (Mikola Lysenko, 2012), here with sorted numbers.
const std = @import("std");
const Face = @import("blocks").layout.Face;

/// First the side toward +x, then -x, and so on for y and z.
pub const Side = u3;

/// A rectangle on one side of the blocks. `wide` goes along x or z. `high` goes up, or along x when it is flat. Sorted as numbers,
/// those that can go on along `wide` come after each other.
pub const Rectangle = packed struct(u64) {
    more_wide: u5 = 0,
    wide: u5,
    more_high: u8 = 0,
    high: u8,
    look: Look,
    /// Which layer of blocks it is on.
    plane: u8,
    side: Side,
    unused: u7 = 0,

    pub const Look = packed struct(u20) {
        round: u4 = 0,
        corners: u8 = all_open,
        kind: u8,
    };

    pub const all_open = 0xff;

    fn toFace(self: Rectangle) Face {
        const x, const y, const z = switch (self.side / 2) {
            0 => .{ self.plane, self.high, @as(u8, self.wide) },
            1 => .{ self.high, self.plane, @as(u8, self.wide) },
            else => .{ @as(u8, self.wide), self.high, self.plane },
        };
        const look = self.look;
        return .{
            .place = .{ .x = x, .y = y, .z = z, .side = self.side, .more_wide = self.more_wide },
            .look = .{ .kind = look.kind, .corners = look.corners, .round = look.round, .more_high = self.more_high },
        };
    }

    /// Whether nothing changes along x or z, so that more of the same can go on there.
    fn isEvenWide(self: Rectangle) bool {
        return if (self.side / 2 == 0) self.isEvenAlong() else self.isEvenAcross();
    }

    fn isEvenHigh(self: Rectangle) bool {
        return if (self.side / 2 == 0) self.isEvenAcross() else self.isEvenAlong();
    }

    fn isEvenAcross(self: Rectangle) bool {
        return (self.look.corners ^ self.look.corners >> 2) & 0b0011_0011 == 0 and self.look.round & 0b0011 == 0;
    }

    fn isEvenAlong(self: Rectangle) bool {
        return (self.look.corners ^ self.look.corners >> 4) & 0b0000_1111 == 0 and self.look.round & 0b1100 == 0;
    }
};

/// The same, but sorted those come after each other that can go on along `high`.
const Upright = packed struct(u64) {
    more_high: u8,
    high: u8,
    more_wide: u5,
    wide: u5,
    look: Rectangle.Look,
    plane: u8,
    side: Side,
    unused: u7 = 0,

    fn from(flat: Rectangle) Upright {
        return .{ .more_high = flat.more_high, .high = flat.high, .more_wide = flat.more_wide, .wide = flat.wide, .look = flat.look, .plane = flat.plane, .side = flat.side };
    }

    fn back(self: Upright) Rectangle {
        return .{ .more_high = self.more_high, .high = self.high, .more_wide = self.more_wide, .wide = self.wide, .look = self.look, .plane = self.plane, .side = self.side };
    }
};

/// Changes the order of `all`, and adds the faces sorted by their side.
pub fn merge(gpa: std.mem.Allocator, all: []Rectangle, out: *std.ArrayList(Face)) !void {
    const numbers: []u64 = @ptrCast(all);
    std.mem.sortUnstable(u64, numbers, {}, std.sort.asc(u64));

    var count: usize = 0;
    for (all) |next| {
        if (count > 0 and goesOnWide(all[count - 1], next)) {
            all[count - 1].more_wide += next.more_wide + 1;
        } else {
            all[count] = next;
            count += 1;
        }
    }

    for (numbers[0..count]) |*number| number.* = @bitCast(Upright.from(@bitCast(number.*)));
    std.mem.sortUnstable(u64, numbers[0..count], {}, std.sort.asc(u64));

    var last: ?Rectangle = null;
    for (numbers[0..count]) |number| {
        const next = @as(Upright, @bitCast(number)).back();
        if (last) |*known| {
            if (goesOnHigh(known.*, next)) {
                known.more_high += next.more_high + 1;
                continue;
            }
            try out.append(gpa, known.toFace());
        }
        last = next;
    }
    if (last) |known| try out.append(gpa, known.toFace());
}

fn goesOnWide(before: Rectangle, next: Rectangle) bool {
    var same = before;
    same.wide = next.wide;
    same.more_wide = next.more_wide;
    const begins_there = @as(u32, before.wide) + before.more_wide + 1 == next.wide;
    return begins_there and same == next and next.isEvenWide();
}

fn goesOnHigh(before: Rectangle, next: Rectangle) bool {
    var same = before;
    same.high = next.high;
    same.more_high = next.more_high;
    const begins_there = @as(u32, before.high) + before.more_high + 1 == next.high;
    return begins_there and same == next and next.isEvenHigh();
}
