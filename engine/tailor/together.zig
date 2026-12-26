//! Work that several threads share.
const std = @import("std");

/// Calls `do` on several threads at once, and comes back when all are done. Whoever asks a fast part for something has to bring it, because
/// what is compiled by itself cannot begin threads.
pub const Together = *const fn (do: *const fn (*anyopaque) callconv(.c) void, with: *anyopaque) callconv(.c) void;

/// Does it for every number below `count`, in no order.
pub fn each(helpers: Together, count: usize, context: anytype, comptime do: fn (@TypeOf(context), usize) void) void {
    const Work = struct {
        context: @TypeOf(context),
        count: usize,
        next: std.atomic.Value(usize) = .init(0),

        fn run(with: *anyopaque) callconv(.c) void {
            const work: *@This() = @ptrCast(@alignCast(with));
            while (true) {
                const number = work.next.fetchAdd(1, .monotonic);
                if (number >= work.count) return;
                do(work.context, number);
            }
        }
    };

    var work: Work = .{ .context = context, .count = count };
    helpers(Work.run, &work);
}

/// One thread for each that the computer can run at once.
pub fn everywhere(do: *const fn (*anyopaque) callconv(.c) void, with: *anyopaque) callconv(.c) void {
    var threads: [63]?std.Thread = @splat(null);
    const cores = std.Thread.getCpuCount() catch 1;
    for (threads[0..@min(cores - 1, threads.len)]) |*thread| thread.* = std.Thread.spawn(.{}, call, .{ do, with }) catch null;
    do(with);
    for (threads) |thread| if (thread) |running| running.join();
}

fn call(do: *const fn (*anyopaque) callconv(.c) void, with: *anyopaque) void {
    do(with);
}
