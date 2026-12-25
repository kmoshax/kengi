//! What a number counts: metres, seconds, or metres per second.
const std = @import("std");

/// `m/s/s` is one `m` and minus two `s`. Sorted by name.
pub const Unit = struct {
    parts: []const Part = &.{},

    pub const none: Unit = .{};

    pub const Part = struct { base: *const Base, power: i8 };

    /// One that is not made of others.
    pub const Base = struct {
        name: []const u8,
        /// `unit piastre: int`
        whole: bool,
    };

    pub fn isNone(self: Unit) bool {
        return self.parts.len == 0;
    }

    pub fn eql(self: Unit, other: Unit) bool {
        if (self.parts.len != other.parts.len) return false;
        for (self.parts, other.parts) |part, same| {
            if (part.base != same.base or part.power != same.power) return false;
        }
        return true;
    }

    pub fn times(self: Unit, arena: std.mem.Allocator, other: Unit) error{OutOfMemory}!Unit {
        return self.joined(arena, other, 1);
    }

    pub fn per(self: Unit, arena: std.mem.Allocator, other: Unit) error{OutOfMemory}!Unit {
        return self.joined(arena, other, -1);
    }

    /// Nothing when this times itself is no unit, as for `m`.
    pub fn root(self: Unit, arena: std.mem.Allocator) error{OutOfMemory}!?Unit {
        const parts = try arena.dupe(Part, self.parts);
        for (parts) |*part| {
            if (@mod(part.power, 2) != 0) return null;
            part.power = @divExact(part.power, 2);
        }
        return .{ .parts = parts };
    }

    fn joined(self: Unit, arena: std.mem.Allocator, other: Unit, sign: i8) error{OutOfMemory}!Unit {
        var parts: std.ArrayList(Part) = try .initCapacity(arena, self.parts.len + other.parts.len);
        for (self.parts) |part| {
            const power = part.power + sign * other.powerOf(part.base);
            if (power != 0) parts.appendAssumeCapacity(.{ .base = part.base, .power = power });
        }
        for (other.parts) |part| {
            const is_new = self.powerOf(part.base) == 0;
            if (is_new) parts.appendAssumeCapacity(.{ .base = part.base, .power = sign * part.power });
        }
        std.mem.sort(Part, parts.items, {}, comesFirst);
        return .{ .parts = parts.items };
    }

    fn powerOf(self: Unit, base: *const Base) i8 {
        for (self.parts) |part| if (part.base == base) return part.power;
        return 0;
    }

    fn comesFirst(_: void, a: Part, b: Part) bool {
        return std.mem.lessThan(u8, a.base.name, b.base.name);
    }

    pub fn format(self: Unit, out: *std.Io.Writer) std.Io.Writer.Error!void {
        var is_first = true;
        for (self.parts) |part| {
            for (0..@intCast(@max(0, part.power))) |_| {
                try out.print("{s}{s}", .{ if (is_first) "" else "*", part.base.name });
                is_first = false;
            }
        }
        if (is_first) try out.writeByte('1');

        for (self.parts) |part| {
            for (0..@intCast(@max(0, -part.power))) |_| try out.print("/{s}", .{part.base.name});
        }
    }
};
