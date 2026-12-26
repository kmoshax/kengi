//! What is known about a program that was started, and what others ask about it.
const std = @import("std");
const core = @import("core");
const all = @import("all.zig");
const linux = std.os.linux;
const posix = std.posix;
const Text = core.Text;

/// What kaflang has in its hands. The place of a program is used again after its end.
pub const Running = struct {
    kept: *Kept,
    life: u32,

    pub fn line(self: Running) ?Text {
        if (self.isOver()) return null;
        self.kept.user_count += 1;
        defer self.kept.leave();
        return .own(core.beside(Kept.nextLine, .{self.kept}) orelse return null);
    }

    pub fn end(self: Running) core.Result(struct { i64, Text, Text }, Text) {
        if (self.isOver()) core.crash("somebody asked already how this program ended");
        self.kept.user_count += 1;
        defer self.kept.leave();

        const found = core.beside(Kept.waitForEnd, .{self.kept});
        if (self.isOver()) core.crash("somebody asked already how this program ended");
        self.kept.is_answered = true;
        if (found.is_too_late) return .{ .bad = self.kept.whyTooLate() };
        const printed: Text = .part(self.kept.untaken());
        const complained: Text = .part(self.kept.complained.items);
        return .{ .good = .{ found.code, printed.copied(), complained.copied() } };
    }

    pub fn stop(self: Running) void {
        if (!self.isOver()) self.kept.stop();
    }

    fn isOver(self: Running) bool {
        return self.life != self.kept.life or self.kept.is_answered;
    }
};

pub const Kept = struct {
    /// Another one for each program that has this place.
    life: u32 = 0,
    next: ?*Kept = null,
    next_free: ?*Kept = null,

    child: std.process.Child = undefined,
    /// Whatever it starts belongs to the same group. 0 when it has ended. A signal looks at this at any time.
    group: std.atomic.Value(posix.pid_t) = .init(0),
    name: Text = .{},
    patience: ?f64 = null,
    /// A file of the system in which somebody leaves a word when the program should end.
    unwanted: posix.fd_t = undefined,
    looking: std.Io.Future(void) = undefined,
    /// What it can read.
    input: []const u8 = &.{},

    /// Everything from `news` to `end` belongs to whoever has this.
    mutex: std.Io.Mutex = .init,
    news: std.Io.Condition = .init,
    printed: std.ArrayList(u8) = .empty,
    /// How much of it was given away line by line.
    taken_count: usize = 0,
    complained: std.ArrayList(u8) = .empty,
    end: ?End = null,

    /// Not one of those that are free.
    is_used: bool = false,
    is_answered: bool = false,
    /// Those that stay for something. The last one tidies up.
    user_count: usize = 0,

    pub const End = struct { code: i64, is_too_late: bool };

    pub fn isRunning(self: *const Kept) bool {
        return self.group.load(.acquire) != 0;
    }

    pub fn stop(self: *Kept) void {
        const word: u64 = 1;
        _ = linux.write(self.unwanted, @ptrCast(&word), @sizeOf(u64));
    }

    pub fn waitForEnd(self: *Kept) End {
        self.mutex.lockUncancelable(core.io.*);
        defer self.mutex.unlock(core.io.*);
        while (self.end == null) self.news.waitUncancelable(core.io.*, &self.mutex);
        return self.end.?;
    }

    fn nextLine(self: *Kept) ?[]const u8 {
        self.mutex.lockUncancelable(core.io.*);
        defer self.mutex.unlock(core.io.*);
        while (true) {
            const rest = self.untaken();
            if (std.mem.indexOfScalar(u8, rest, '\n')) |length| return self.take(rest[0..length], length + 1);
            if (self.end != null) return if (rest.len > 0) self.take(rest, rest.len) else null;
            self.news.waitUncancelable(core.io.*, &self.mutex);
        }
    }

    fn untaken(self: *const Kept) []const u8 {
        return self.printed.items[self.taken_count..];
    }

    fn take(self: *Kept, letters: []const u8, count: usize) []const u8 {
        const line = core.space(u8, letters.len);
        @memcpy(line, letters);
        self.taken_count += count;

        const is_mostly_taken = self.taken_count > 1 << 16 and self.taken_count > self.printed.items.len / 2;
        if (is_mostly_taken) {
            self.printed.replaceRangeAssumeCapacity(0, self.taken_count, &.{});
            self.taken_count = 0;
        }
        return line;
    }

    fn whyTooLate(self: *const Kept) Text {
        return core.join(.{ self.name, Text.fixed(" took longer than "), self.patience.?, Text.fixed("s, so it was ended") });
    }

    fn leave(self: *Kept) void {
        self.user_count -= 1;
        if (self.is_answered and self.user_count == 0) all.giveBack(self);
    }
};
