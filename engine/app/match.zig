const std = @import("std");
const net = @import("network");
const Host = @import("host").Host;
const Options = @import("options.zig").Options;

/// A server on its own thread, so that drawing never slows it down.
pub const Match = struct {
    host: Host,
    server: net.Server,
    thread: std.Thread,
    over: std.atomic.Value(bool) = .init(false),
    /// Time stands still, for whoever has to do something that is not part of the match.
    rests: std.atomic.Value(bool) = .init(false),
    tick_count: u32 = 0,
    /// Nanoseconds, without the first second, which includes starting up.
    slowest_tick: i96 = 0,
    all_ticks: i96 = 0,

    /// It must stay where it is until `end`.
    pub fn start(self: *Match, gpa: std.mem.Allocator, io: std.Io, options: Options) !void {
        self.* = .{
            .host = try .init(gpa, io, options.game, options.world),
            .server = undefined,
            .thread = undefined,
        };
        errdefer self.host.deinit();
        self.host.shared.pieces.people.model_count = options.characterCount();

        self.server = try .init(gpa, &self.host, options.port);
        self.server.tick_count = @intFromFloat(options.clock * net.rate);
        options.makeWorse(&self.server.wire);
        self.server.addBots(options.bots);
        self.thread = try std.Thread.spawn(.{}, run, .{self});
    }

    pub fn end(self: *Match) void {
        self.over.store(true, .release);
        self.thread.join();
        self.server.deinit();
        self.host.deinit();
    }

    fn run(self: *Match) void {
        const io = self.host.io;
        var next = net.now(io);
        while (!self.over.load(.acquire)) {
            if (self.rests.load(.acquire)) {
                const since = net.now(io);
                std.Io.sleep(io, .fromMilliseconds(1), .awake) catch return;
                next += net.now(io) - since;
                continue;
            }
            const began = net.now(io);
            if (began < next) {
                std.Io.sleep(io, .fromNanoseconds(next - began), .awake) catch return;
                continue;
            }
            // After a long stop, carry on from here instead of racing to catch up.
            if (began - next > std.time.ns_per_s) next = began;
            next += std.time.ns_per_s / net.rate;

            self.host.refresh();
            self.server.tick();
            self.measure(net.now(io) - began);
        }
    }

    fn measure(self: *Match, spent: i96) void {
        self.tick_count += 1;
        if (self.tick_count <= net.rate) return;
        self.slowest_tick = @max(self.slowest_tick, spent);
        self.all_ticks += spent;
    }
};
