//! `telling.zig` as an object of its own. It is the same for every program, so whoever makes a program out of what `kaf write` wrote makes
//! this once and adds it.
const std = @import("std");
const telling = @import("telling.zig");

/// If even telling goes wrong, there is nobody left to tell it.
pub const panic = std.debug.simple_panic;

comptime {
    @export(&telling.tell, .{ .name = telling.name });
}
