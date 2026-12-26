//! What works through many numbers is compiled by LLVM into fast parts. All the rest gives orders and waits, so the compiler's own
//! backend is good enough for it, which takes a few seconds for the whole engine instead of minutes.
//!
//!     pub const pack = hot.function("bc7.pack", packNow);
//!
//! 1. `pack` has the type of `packNow` and is called like it. Within a fast part it is `packNow`. Everywhere else it asks the part.
//! 2. Both sides are made of this one line, so they cannot disagree. The files beside this one say what is in each part. A function that
//!    is missing there does not link.
//! 3. The two backends call the functions of Zig in different ways, and each program counts its errors for itself. So arguments and
//!    result go through memory (`border.zig`), errors by their names, and an allocator is lent for the time of the call.
//! 4. Whatever else they do not understand in the same way does not compile, and types that lie in memory in different ways do not
//!    link (`crossing.zig`).
//! 5. Each part has globals of its own, so nothing hot may have any.
const side = @import("side").side;
const Border = @import("border.zig").Border;

pub const panic = @import("panic.zig").panic;
pub const layoutOf = @import("crossing.zig").layoutOf;

comptime {
    _ = @import("panic.zig");
}

pub fn function(comptime name: []const u8, comptime now: anytype) @TypeOf(now) {
    if (side == .whole) return now;

    const border = Border("hot " ++ name, now);
    if (side == .outside) return border.callable;
    border.open();
    return now;
}
