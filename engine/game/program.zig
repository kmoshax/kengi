//! The game program. The engine starts it, and starts it again whenever the game code changes or crashes.
//! The world is in shared memory, so it outlives this program.
const std = @import("std");
const Shared = @import("shared").Shared;
const memory = @import("shared").memory;
const game = @import("play").Game(@import("game"));

pub fn main(init: std.process.Init.Minimal) !void {
    // Ctrl+C reaches every program in the terminal. The engine decides when we end.
    std.posix.sigaction(.INT, &.{ .handler = .{ .handler = std.posix.SIG.IGN }, .mask = std.posix.sigemptyset(), .flags = 0 }, null);
    var args = init.args.iterate();
    _ = args.next();
    const file = try std.fmt.parseInt(i32, args.next() orelse return error.StartedWithoutEngine, 10);
    const engine = std.os.linux.getppid();
    const s = try memory.open(file);

    game.attach(s);
    var done = @atomicLoad(u32, &s.asked, .acquire);
    // Tells the engine we are ready. A command that made the previous program crash is skipped.
    @atomicStore(u32, &s.answered, done, .release);
    @atomicStore(u32, &s.ready, s.ready +% 1, .release);
    memory.wake(&s.ready);

    while (true) {
        memory.wait(&s.asked, done, 500);
        const asked = @atomicLoad(u32, &s.asked, .acquire);
        if (asked == done) {
            // Never outlive the engine.
            if (std.os.linux.getppid() != engine) return;
            continue;
        }
        game.run(s);
        done = asked;
        @atomicStore(u32, &s.answered, done, .release);
        memory.wake(&s.answered);
    }
}
