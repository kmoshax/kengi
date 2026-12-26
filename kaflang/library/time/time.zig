//! What a clock says, and staying for some time.
const core = @import("core");

pub fn sleep(seconds: f64) void {
    core.sleep(seconds);
}
