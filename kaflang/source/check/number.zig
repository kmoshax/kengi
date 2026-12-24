const std = @import("std");
const Unit = @import("unit.zig").Unit;

/// `int`, `float`, `u8`, or one of them with a unit.
pub const Number = struct {
    whole: bool,
    signed: bool = true,
    bits: u8 = 64,
    unit: Unit = .none,

    pub const int: Number = .{ .whole = true };
    pub const float: Number = .{ .whole = false };

    const Named = struct { []const u8, Number };
    const named = [_]Named{
        .{ "int", int },
        .{ "float", float },
        .{ "i8", .{ .whole = true, .bits = 8 } },
        .{ "i16", .{ .whole = true, .bits = 16 } },
        .{ "i32", .{ .whole = true, .bits = 32 } },
        .{ "i64", int },
        .{ "u8", .{ .whole = true, .bits = 8, .signed = false } },
        .{ "u16", .{ .whole = true, .bits = 16, .signed = false } },
        .{ "u32", .{ .whole = true, .bits = 32, .signed = false } },
        .{ "u64", .{ .whole = true, .bits = 64, .signed = false } },
        .{ "f32", .{ .whole = false, .bits = 32 } },
        .{ "f64", float },
    };

    pub fn called(name: []const u8) ?Number {
        for (named) |entry| if (std.mem.eql(u8, entry[0], name)) return entry[1];
        return null;
    }

    pub fn with(self: Number, unit: Unit) Number {
        var number = self;
        number.unit = unit;
        return number;
    }

    /// The same size, whatever it counts.
    pub fn sameKind(self: Number, other: Number) bool {
        return self.whole == other.whole and self.signed == other.signed and self.bits == other.bits;
    }

    /// Any value of `other` can become one of these without being asked for: `int` a `float`, and `u8` an `int`.
    pub fn takes(self: Number, other: Number) bool {
        if (!self.unit.eql(other.unit)) return false;
        if (!self.whole) return other.whole or self.bits >= other.bits;
        if (!other.whole) return false;
        if (self.signed == other.signed) return self.bits >= other.bits;
        return self.signed and self.bits > other.bits;
    }

    pub fn canHold(self: Number, value: i128) bool {
        if (!self.whole) return true;
        const magnitude_bits: u7 = @intCast(if (self.signed) self.bits - 1 else self.bits);
        const end = @as(i128, 1) << magnitude_bits;
        const lowest = if (self.signed) -end else 0;
        return value >= lowest and value < end;
    }

    pub fn format(self: Number, out: *std.Io.Writer) std.Io.Writer.Error!void {
        const is_usual = self.sameKind(if (self.whole) int else float);
        if (is_usual and !self.unit.isNone()) return out.print("{f}", .{self.unit});

        for (named) |entry| {
            if (!self.sameKind(entry[1])) continue;
            try out.writeAll(entry[0]);
            break;
        }
        if (!self.unit.isNone()) try out.print("<{f}>", .{self.unit});
    }
};
