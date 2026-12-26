//! Looks a thousand times a second at where this program is, so that a check can say what takes so long.
const std = @import("std");
const work = @import("work.zig");
const linux = std.os.linux;
const contextOf = std.debug.cpu_context.fromPosixSignalContext;

/// Nobody calls so deep that it takes more bytes.
const most_stack = 64 * 1024 * 1024;

/// Where the stack was when it began. 0 until then.
var outermost: usize = 0;

/// Before each command of the engine, which may want it at any time.
pub fn begin() void {
    if (outermost != 0 or !work.shared.samples.are_wanted) return;
    outermost = @frameAddress();
    std.posix.sigaction(.PROF, &.{ .handler = .{ .sigaction = look }, .mask = std.posix.sigemptyset(), .flags = linux.SA.SIGINFO | linux.SA.RESTART }, null);

    // The kernel wants microseconds where the standard library writes nanoseconds.
    const millisecond: linux.timespec = .{ .sec = 0, .nsec = 1000 };
    _ = linux.setitimer(@backingInt(linux.ITIMER.PROF), &.{ .it_interval = millisecond, .it_value = millisecond }, null);
}

/// Each function that keeps its frame has written down where the one before it kept its own, and who called.
fn look(_: linux.SIG, _: *const linux.siginfo_t, context: ?*anyopaque) callconv(.c) void {
    const samples = &work.shared.samples;
    if (samples.count == samples.stacks.len) return;
    const at = contextOf(context) orelse return;

    const stack = &samples.stacks[samples.count];
    stack.addresses = @splat(0);
    stack.addresses[0] = at.getPc();
    var frame: usize = at.getFp();
    const innermost = @frameAddress();
    for (stack.addresses[1..]) |*address| {
        const is_ours = frame > innermost -| most_stack and frame < outermost + 4096 and frame % @alignOf(usize) == 0;
        if (!is_ours) break;
        const words: *const [2]usize = @ptrFromInt(frame);
        address.* = words[1];
        if (words[0] <= frame) break;
        frame = words[0];
    }
    samples.count += 1;
}
