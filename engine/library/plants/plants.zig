//! Plants for games. The engine's piece `plants` draws them.
const std = @import("std");
const engine = @import("engine");
const hills = @import("hills");
const math = @import("math");
const piece = @import("plants");
const layout = piece.layout;
const Square = piece.Square;

const Description = struct {
    /// Squares along each side.
    side: u32,
    dense: f32,
    herbs: [layout.most_herbs]layout.Herb,
    swards: [layout.most_swards]layout.Sward,
};

var description: ?Description = null;
var squareAt: *const fn (x: f64, z: f64) Square = undefined;

pub fn begin(size: f64, dense: f64, swards: anytype, sow: anytype) Plants {
    if (description != null) @panic("a game says only once what grows");

    const Sowing = struct {
        var sower: @TypeOf(sow) = undefined;

        fn square(x: f64, z: f64) Square {
            var made: Square = .{};
            sower.run(.{.{ .middle = .{ x, z }, .made = &made }});
            return made;
        }
    };
    Sowing.sower = sow;
    squareAt = Sowing.square;
    description = describe(size, dense, swards);
    return .{};
}

fn describe(size: f64, dense: f64, swards: anytype) Description {
    if (swards.items.len > layout.most_swards) @panic("there are up to eight swards");
    var made: Description = .{ .side = @intFromFloat(size / layout.square), .dense = @floatCast(dense), .herbs = undefined, .swards = @splat(.{ .first = 0, .count = 0 }) };
    @memset(std.mem.asBytes(&made.herbs), 0);

    var count: u32 = 0;
    for (swards.items, made.swards[0..swards.items.len]) |sward, *known| {
        if (count + sward.items.len > layout.most_herbs) @panic("all swards together have up to 32 herbs");
        known.* = .{ .first = count, .count = @intCast(sward.items.len) };
        var all: f64 = 0;
        for (sward.items) |herb| all += herb.parts;
        var until: f64 = 0;
        for (sward.items) |herb| {
            until += herb.parts / all;
            made.herbs[count] = herbOf(herb, @floatCast(until));
            count += 1;
        }
    }
    return made;
}

fn herbOf(herb: anytype, until: f32) layout.Herb {
    return .{
        .form = switch (herb.form) {
            inline else => |form| @field(layout.Form, @tagName(form)),
        },
        .length = @floatCast(herb.length),
        .width = @floatCast(herb.width),
        .lean = @floatCast(herb.lean),
        .bend = @floatCast(herb.bend),
        .head = @floatCast(herb.head),
        .until = until,
        .patchy = @floatCast(herb.patchy),
        .color = hills.brightnessOf(@floatCast(herb.color)),
        .rough = 0.42,
        .head_color = hills.brightnessOf(@floatCast(herb.headColor)),
    };
}

/// What the engine's library asks.
pub const PartOfWorld = struct {
    pub fn now() piece.Trunks {
        return .{};
    }

    pub fn begin(_: bool) void {
        const wanted = description orelse return;
        const share = &engine.shared.*.pieces.plants;
        const is_same = std.mem.eql(u8, std.mem.asBytes(&wanted.herbs), std.mem.asBytes(&share.herbs)) and
            std.meta.eql(wanted.swards, share.swards) and wanted.dense == share.dense;
        if (is_same and wanted.side == share.side and isSown(share)) return;

        share.dense = wanted.dense;
        share.herbs = wanted.herbs;
        share.swards = wanted.swards;
        share.side = wanted.side;
        hills.inRows(share.side, share, sowRow);
        share.version += 1;
    }
};

/// Whether an earlier program sowed the same. A few thousand squares tell.
fn isSown(share: *const piece.Share) bool {
    const every = 1021;
    var number: usize = 0;
    while (number < @as(usize, share.side) * share.side) : (number += every) {
        const square = squareAt(placeOf(share.side, number % share.side), placeOf(share.side, number / share.side));
        if (!std.meta.eql(square, share.squares[number])) return false;
    }
    return true;
}

fn sowRow(share: *piece.Share, z: usize) void {
    for (0..share.side) |x| share.squares[z * share.side + x] = squareAt(placeOf(share.side, x), placeOf(share.side, z));
}

fn placeOf(side: u32, number: usize) f64 {
    return (@as(f64, @floatFromInt(number)) - @as(f64, @floatFromInt(side / 2)) + 0.5) * layout.square;
}

pub fn Bed(comptime Field: type) type {
    return struct {
        middle: [2]f64,
        made: *Square,

        const Self = @This();

        pub fn x(self: Self) f64 {
            return self.middle[0];
        }

        pub fn z(self: Self) f64 {
            return self.middle[1];
        }

        pub fn sow(self: Self, field: Field, thick: f64) void {
            self.made.sward = @intCast(@backingInt(field));
            self.made.thick = @intFromFloat(std.math.clamp(thick, 0, 1) * 255);
        }
    };
}

pub const Plants = struct {};
