const owning = @import("owning.zig");

/// `fn(A, B) -> C`, with what it uses from around it. `Given` is a tuple.
pub fn Function(comptime Given: type, comptime Result: type) type {
    return struct {
        uses: owning.Hidden = .{},
        call: *const fn (?*const anyopaque, Given) Result,

        pub const Takes = Given;
        pub const Gives = Result;

        /// What is given still belongs to the caller.
        pub fn run(self: @This(), given: Given) Result {
            return self.give(owning.lent(given));
        }

        /// It belongs to the function now, as far as it was not lent.
        pub fn give(self: @This(), given: Given) Result {
            return self.call(self.uses.value, given);
        }
    };
}
