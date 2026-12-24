//! The game program. The engine starts it, and starts it again whenever the game code changes or crashes.
//! The world is in shared memory, so it outlives this program.
const std = @import("std");
const bridge = @import("bridge");
const game = @import("play").Game(@import("game"));
const linux = std.os.linux;

pub fn main(init: std.process.Init.Minimal) !void {
    ignoreCtrlC();
    var arguments = init.args.iterate();
    _ = arguments.next();
    const file = try std.fmt.parseInt(i32, arguments.next() orelse return error.StartedWithoutEngine, 10);
    const engine = linux.getppid();
    const shared = try bridge.open(file);

    game.attach(shared);
    var done = @atomicLoad(u32, &shared.asked, .acquire);
    // Tells the engine we are ready. A command that made the previous program crash is skipped.
    @atomicStore(u32, &shared.answered, done, .release);
    @atomicStore(u32, &shared.ready, shared.ready +% 1, .release);
    bridge.wake(&shared.ready);

    while (true) {
        bridge.wait(&shared.asked, done, 500);
        const asked = @atomicLoad(u32, &shared.asked, .acquire);
        if (asked == done) {
            const engine_is_gone = linux.getppid() != engine;
            if (engine_is_gone) return;
            continue;
        }
        game.run(shared);
        done = asked;
        @atomicStore(u32, &shared.answered, done, .release);
        bridge.wake(&shared.answered);
    }
}

/// It reaches every program in the terminal, but the engine decides when we end.
fn ignoreCtrlC() void {
    std.posix.sigaction(.INT, &.{ .handler = .{ .handler = std.posix.SIG.IGN }, .mask = std.posix.sigemptyset(), .flags = 0 }, null);
}
