const std = @import("std");
const Unit = @import("unit.zig").Unit;

/// `int`, `float`, `u8`, or one of them with a unit. Also two, three or four of them side by side, as in `vec3<m>`.
pub const Number = struct {
    whole: bool,
    signed: bool = true,
    bits: u8 = 64,
    unit: Unit = .none,
    /// How many there are side by side.
    wide: u8 = 1,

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

    pub fn sideBySide(self: Number, wide: u8) Number {
        var number = self;
        number.wide = wide;
        return number;
    }

    /// One of those that are side by side.
    pub fn part(self: Number) Number {
        return self.sideBySide(1);
    }

    /// The same size, whatever it counts.
    pub fn sameKind(self: Number, other: Number) bool {
        return self.whole == other.whole and self.signed == other.signed and self.bits == other.bits and self.wide == other.wide;
    }

    /// Any value of `other` can become one of these without being asked for: `int` a `float`, and `u8` an `int`.
    pub fn takes(self: Number, other: Number) bool {
        if (!self.unit.eql(other.unit) or self.wide != other.wide) return false;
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
        if (self.wide > 1) {
            const is_plain = self.part().sameKind(float) and self.unit.isNone();
            return if (is_plain) out.print("vec{d}", .{self.wide}) else out.print("vec{d}<{f}>", .{ self.wide, self.part() });
        }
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
