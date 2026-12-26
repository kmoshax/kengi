//! What a clock says, and staying for some time.
const std = @import("std");
const core = @import("core");

pub fn clock() i64 {
    return @intCast(std.Io.Timestamp.now(core.io.*, .real).nanoseconds);
}

pub fn sleep(seconds: f64) void {
    core.sleep(seconds);
}
