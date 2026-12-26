//! What a function gives that may fail.

pub fn Result(comptime Value: type, comptime Bad: type) type {
    return union(enum) {
        good: Value,
        bad: Bad,

        pub const is_result = true;
        pub const Mistake = Bad;
    };
}

pub fn mayFail(comptime Given: type) bool {
    return @typeInfo(Given) == .@"union" and @hasDecl(Given, "is_result");
}

/// What a function gives that hands on what goes wrong in `Lent`, which was lent to it.
pub fn Through(comptime Value: type, comptime Lent: type) type {
    return if (mayFail(Lent.Gives)) Result(Value, Lent.Gives.Mistake) else Value;
}

pub fn good(comptime Whole: type, value: Good(Whole)) Whole {
    return if (comptime mayFail(Whole)) .{ .good = value } else value;
}

/// What it is when nothing has failed.
pub fn Good(comptime Given: type) type {
    return if (mayFail(Given)) @FieldType(Given, "good") else Given;
}
