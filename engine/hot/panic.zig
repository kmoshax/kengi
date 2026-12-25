//! A part that finds a mistake lets the rest of the engine tell about it and stop, because whatever can read stack traces is larger
//! than most parts.
const std = @import("std");
const side = @import("side").side;

const name = "hot panic";

/// For the root file of every part.
pub const panic = std.debug.FullPanic(tell);

fn tell(message: []const u8, from: ?usize) noreturn {
    @branchHint(.cold);
    const outside = @extern(*const fn ([*]const u8, usize, usize) callconv(.c) noreturn, .{ .name = name });
    outside(message.ptr, message.len, from orelse @returnAddress());
}

comptime {
    if (side == .outside) @export(&listen, .{ .name = name });
}

fn listen(message: [*]const u8, len: usize, from: usize) callconv(.c) noreturn {
    std.debug.defaultPanic(message[0..len], from);
}
