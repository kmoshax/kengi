//! A number just as it is written. No `f64` is exactly 0.009, so a number stays two whole numbers, one divided by the other, until
//! everything is worked out, and is rounded once.
const std = @import("std");
const Whole = std.math.big.int.Managed;

const Error = error{OutOfMemory};

pub const Exact = struct {
    top: Whole,
    bottom: Whole,

    pub fn of(arena: std.mem.Allocator, value: u64) Error!Exact {
        return .{ .top = try .initSet(arena, value), .bottom = try .initSet(arena, 1) };
    }

    /// `0.25`, or `2.5e-3`. The reader has made sure that it is a number.
    pub fn read(arena: std.mem.Allocator, digits: []const u8) Error!Exact {
        const mark = std.mem.indexOfScalar(u8, digits, 'e');
        const before = digits[0 .. mark orelse digits.len];
        var power: i32 = if (mark) |at| std.fmt.parseInt(i32, digits[at + 1 ..], 10) catch unreachable else 0;
        if (std.mem.indexOfScalar(u8, before, '.')) |point| power -= @intCast(before.len - point - 1);

        const only_digits = try std.mem.replaceOwned(u8, arena, before, ".", "");
        var found = try of(arena, 0);
        found.top.setString(10, only_digits) catch |why| switch (why) {
            error.OutOfMemory => return error.OutOfMemory,
            else => unreachable,
        };

        const ten: Whole = try .initSet(arena, 10);
        var scale: Whole = try .init(arena);
        try scale.pow(&ten, @abs(power));
        const scaled: Exact = .{ .top = scale, .bottom = try .initSet(arena, 1) };
        return if (power < 0) found.per(arena, scaled) else found.times(arena, scaled);
    }

    pub fn times(self: Exact, arena: std.mem.Allocator, other: Exact) Error!Exact {
        return simplest(arena, self.top, other.top, self.bottom, other.bottom);
    }

    pub fn per(self: Exact, arena: std.mem.Allocator, other: Exact) Error!Exact {
        return simplest(arena, self.top, other.bottom, self.bottom, other.top);
    }

    /// `3/6` is `1/2`.
    fn simplest(arena: std.mem.Allocator, top_one: Whole, top_other: Whole, bottom_one: Whole, bottom_other: Whole) Error!Exact {
        var top: Whole = try .init(arena);
        var bottom: Whole = try .init(arena);
        try top.mul(&top_one, &top_other);
        try bottom.mul(&bottom_one, &bottom_other);
        if (top.eqlZero()) return of(arena, 0);

        var shared: Whole = try .init(arena);
        try shared.gcd(&top, &bottom);
        var nothing: Whole = try .init(arena);
        var found: Exact = .{ .top = try .init(arena), .bottom = try .init(arena) };
        try found.top.divTrunc(&nothing, &top, &shared);
        try found.bottom.divTrunc(&nothing, &bottom, &shared);
        return found;
    }

    pub fn isWhole(self: Exact) bool {
        return (self.bottom.toInt(u64) catch 0) == 1;
    }

    /// Nothing when it is too big.
    pub fn whole(self: Exact) ?u64 {
        return self.top.toInt(u64) catch null;
    }

    /// The `Float` that is nearest to it. One that is almost nothing counts as nothing, as it does in every program.
    pub fn nearest(self: Exact, arena: std.mem.Allocator, comptime Float: type) Error!Float {
        if (self.top.eqlZero()) return 0;

        // Enough bits that whatever is left over can only decide between two neighbours, and the last bit says whether there is any.
        const wanted_bits = 80;
        const shift = wanted_bits - (@as(i32, @intCast(self.top.bitCountAbs())) - @as(i32, @intCast(self.bottom.bitCountAbs())));
        var top: Whole = try .init(arena);
        var bottom: Whole = try .init(arena);
        try top.shiftLeft(&self.top, @intCast(@max(0, shift)));
        try bottom.shiftLeft(&self.bottom, @intCast(@max(0, -shift)));

        var times_there: Whole = try .init(arena);
        var left_over: Whole = try .init(arena);
        try times_there.divTrunc(&left_over, &top, &bottom);
        const bits = (times_there.toInt(u128) catch unreachable) | @intFromBool(!left_over.eqlZero());
        const found = std.math.ldexp(@as(Float, @floatFromInt(bits)), -shift);
        return if (@abs(found) < std.math.floatMin(Float)) 0 else found;
    }
};
