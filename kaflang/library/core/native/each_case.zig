const std = @import("std");
const everywhere = @import("owning.zig").everywhere;

/// `[Value; Case]`, which has one value for each case of an enum. Whoever writes it down by names asks for `Case`.
pub fn EachCase(comptime Case_: type, comptime Value_: type) type {
    return struct {
        /// In the order of the cases.
        values: [std.enums.values(Case).len]Value,

        const Self = @This();
        pub const is_each_case = true;
        pub const Case = Case_;
        pub const Value = Value_;

        pub fn cases() []const Case {
            return std.enums.values(Case);
        }

        pub fn keySlice(_: *const Self) []const Case {
            return cases();
        }

        pub fn valueSlice(self: *const Self) []const Value {
            return &self.values;
        }
    };
}

/// The same for all of them.
pub fn forEachCase(comptime Made: type, value: Made.Value) Made {
    return .{ .values = everywhere(@FieldType(Made, "values"), value) };
}

/// Kaf numbers the cases from 0 on.
pub fn placeOf(case: anytype) usize {
    return @backingInt(case);
}
