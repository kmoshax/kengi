const Hidden = @import("owning.zig").Hidden;

/// `fn(A, B) -> C`, with what it uses from around it. `Given` is a tuple.
pub fn Function(comptime Given: type, comptime Result: type) type {
    return struct {
        uses: Hidden = .{},
        call: *const fn (?*const anyopaque, Given) Result,

        pub const Takes = Given;
        pub const Gives = Result;

        pub fn run(self: @This(), given: Given) Result {
            return self.call(self.uses.value, given);
        }
    };
}
