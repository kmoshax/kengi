//! Looks at the wakes and tells what cannot be. Nothing raises waves much higher than itself: whoever does is lifted by its own.
const math = @import("math");
const Watch = @import("watch").Watch;
const Pushes = @import("pushes.zig").Pushes;
const Share = @import("water.zig").Share;
const inPeriod = @import("waves.zig").inPeriod;
const V2 = math.V2;

/// Only whoever pushed the water within so many seconds.
const recent = 0.5;

pub fn look(share: *const Share, clock: f64, watch: *Watch) void {
    if (!share.is_there) return;
    const time = inPeriod(clock);
    var last = share.pushes.lasts(time, recent);
    while (last.next()) |push| {
        const wake = share.pushes.at(&share.rings, push.place, time);
        const largest = share.pushes.largestNear(push.place, time);
        _ = watch.look(.{
            .what = "a wake is higher than what makes it",
            .amount = @abs(wake.height) / largest,
            .limit = 1,
            .at = .{ push.place[0], share.look.level + wake.height, push.place[1] },
            .who = push.trail,
        });
    }
}
