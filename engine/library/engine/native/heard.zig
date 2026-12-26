//! What others do to our own player, the server says a moment after it happened, because we are ahead of it. For whoever plays it
//! happens when they hear of it: otherwise every such picture and sound would begin in its middle.
const std = @import("std");
const isNamed = @import("blend.zig").isNamed;
const worlds = @import("world.zig");

/// In seconds. What we knew that early we have guessed ourselves.
const at_once = 0.04;
/// What is that old was over before we came, or before the connection was there again.
const long_ago = 1;
/// The server may say that what we had guessed happened a little sooner or later.
const same = 0.1;

const Heard = struct {
    began: f64 = -std.math.inf(f64),
    late: f64 = 0,

    fn hear(self: *Heard, began: *f64, clock: f64) void {
        if (began.* > clock) return;

        const is_known = @abs(began.* - self.began) < same;
        if (!is_known) {
            const late = clock - began.*;
            self.* = .{ .began = began.*, .late = if (late > at_once and late < long_ago) late else 0 };
        }
        began.* += self.late;
    }
};

/// For the one of its kind that is played at this computer.
pub fn Ears(comptime Known: type) type {
    const Data = @FieldType(worlds.Pool(Known).Place, "data");

    return struct {
        heard: [momentsIn(Data)]Heard = @splat(.{}),

        const Self = @This();

        pub fn hear(self: *Self, data: *Data, clock: f64) void {
            hearAll(data, &self.heard, clock);
        }
    };
}

fn hearAll(value: anytype, heard: []Heard, clock: f64) void {
    const T = @typeInfo(@TypeOf(value)).pointer.child;
    if (comptime momentsIn(T) == 0) return;
    if (comptime isNamed(T, "Moment")) return heard[0].hear(&value.began, clock);

    switch (@typeInfo(T)) {
        .optional => if (value.*) |*inside| hearAll(inside, heard, clock),
        .array => |info| {
            const each = comptime momentsIn(info.child);
            for (value, 0..) |*item, place| hearAll(item, heard[place * each ..][0..each], clock);
        },
        .@"struct" => |info| {
            comptime var first = 0;
            inline for (info.field_names) |name| {
                const amount = comptime momentsIn(@FieldType(T, name));
                hearAll(&@field(value, name), heard[first..][0..amount], clock);
                first += amount;
            }
        },
        else => comptime unreachable,
    }
}

fn momentsIn(comptime T: type) usize {
    @setEvalBranchQuota(100_000);
    if (isNamed(T, "Moment")) return 1;
    return switch (@typeInfo(T)) {
        .optional => |info| momentsIn(info.child),
        .array => |info| info.len * momentsIn(info.child),
        .@"struct" => |info| {
            if (@hasDecl(T, "is_thing")) return 0;
            var amount: usize = 0;
            for (info.field_names) |name| amount += momentsIn(@FieldType(T, name));
            return amount;
        },
        else => 0,
    };
}
