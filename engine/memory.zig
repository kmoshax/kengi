//! Memory shared by the engine and the game program, and a way to wait for each other without burning the CPU.
//! Linux only for now. Windows needs the same three functions with a named section and events.
const std = @import("std");
const kit = @import("kit");
const linux = std.os.linux;

pub fn create() !struct { file: std.posix.fd_t, shared: *kit.Shared } {
    const file = try std.posix.memfd_create("kengi", 0);
    if (linux.errno(linux.ftruncate(file, @sizeOf(kit.Shared))) != .SUCCESS) return error.OutOfMemory;
    return .{ .file = file, .shared = try open(file) };
}

pub fn open(file: std.posix.fd_t) !*kit.Shared {
    const bytes = try std.posix.mmap(null, @sizeOf(kit.Shared), .{ .READ = true, .WRITE = true }, .{ .TYPE = .SHARED }, file, 0);
    return @ptrCast(@alignCast(bytes.ptr));
}

/// Returns when `word` is no longer `old`, or after about `ms` milliseconds.
pub fn wait(word: *const u32, old: u32, ms: u32) void {
    // Most answers arrive within microseconds, sooner than sleeping and waking would take.
    for (0..2000) |_| {
        if (@atomicLoad(u32, word, .acquire) != old) return;
        std.atomic.spinLoopHint();
    }
    const time: linux.timespec = .{ .sec = ms / 1000, .nsec = @as(isize, ms % 1000) * 1_000_000 };
    _ = linux.futex_4arg(word, .{ .cmd = .WAIT, .private = false }, old, &time);
}

pub fn wake(word: *const u32) void {
    _ = linux.futex_3arg(word, .{ .cmd = .WAKE, .private = false }, 1);
}
