//! Every program that was started. They are ended with this one, also by a crash or a signal, but not by KILL, which nobody can catch.
const std = @import("std");
const core = @import("core");
const Kept = @import("kept.zig").Kept;
const linux = std.os.linux;
const posix = std.posix;

/// A signal may come at any time, so the list only ever grows, and places are used again.
var first: std.atomic.Value(?*Kept) = .init(null);
var first_free: ?*Kept = null;

pub fn place() *Kept {
    watch();
    if (first_free) |kept| {
        first_free = kept.next_free;
        kept.next_free = null;
        return kept;
    }
    const kept = core.lasting.create(Kept) catch @panic("there is no memory left");
    kept.* = .{};
    return kept;
}

/// It runs now.
pub fn add(kept: *Kept) void {
    var each = first.load(.monotonic);
    while (each) |known| : (each = known.next) if (known == kept) return;
    kept.next = first.load(.monotonic);
    first.store(kept, .release);
}

pub fn giveBack(kept: *Kept) void {
    tidyUp(kept);
    free(kept);
}

/// Nothing was started.
pub fn free(kept: *Kept) void {
    const before = kept.*;
    kept.* = .{ .life = before.life +% 1, .next = before.next, .next_free = first_free };
    first_free = kept;
}

fn tidyUp(kept: *Kept) void {
    kept.looking.await(core.io.*);
    _ = linux.close(kept.unwanted);
    kept.name.drop();
    core.lasting.free(kept.input);
    kept.printed.deinit(core.lasting);
    kept.complained.deinit(core.lasting);
}

/// A signal ends this program, so whatever they leave behind goes too.
pub var must_end: std.atomic.Value(bool) = .init(false);

var is_watching = false;

fn watch() void {
    if (is_watching) return;
    is_watching = true;
    core.before_end.* = endAll;

    const action: posix.Sigaction = .{ .handler = .{ .handler = onSignal }, .mask = posix.sigfillset(), .flags = posix.SA.RESETHAND };
    for ([_]posix.SIG{ .INT, .TERM, .HUP }) |signal| {
        var before: posix.Sigaction = undefined;
        posix.sigaction(signal, null, &before);
        // Somebody wants this program to live on.
        const is_ignored = before.handler.handler == posix.SIG.IGN;
        if (!is_ignored) posix.sigaction(signal, &action, null);
    }
}

fn endAll() void {
    var each = first.load(.monotonic);
    while (each) |kept| : (each = kept.next) if (kept.isRunning()) kept.stop();

    each = first.swap(null, .monotonic);
    while (each) |kept| {
        each = kept.next;
        if (kept.is_used) {
            _ = kept.waitForEnd();
            tidyUp(kept);
        }
        core.lasting.destroy(kept);
    }
}

/// Only what may be done in the middle of anything else. The signal comes again when this has ended, and ends the program.
fn onSignal(signal: posix.SIG) callconv(.c) void {
    must_end.store(true, .release);
    signalAll(.TERM);
    const tick: linux.timespec = .{ .sec = 0, .nsec = 10 * std.time.ns_per_ms };
    var ticks_left: usize = 200;
    while (anyRuns() and ticks_left > 0) : (ticks_left -= 1) _ = linux.nanosleep(&tick, null);
    signalAll(.KILL);
    posix.kill(linux.getpid(), signal) catch {};
}

fn signalAll(signal: posix.SIG) void {
    var each = first.load(.acquire);
    while (each) |kept| : (each = kept.next) {
        const group = kept.group.load(.acquire);
        if (group != 0) posix.kill(-group, signal) catch {};
    }
}

fn anyRuns() bool {
    var each = first.load(.acquire);
    while (each) |kept| : (each = kept.next) if (kept.isRunning()) return true;
    return false;
}
