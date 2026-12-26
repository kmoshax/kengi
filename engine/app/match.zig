const std = @import("std");
const net = @import("network");
const scene = @import("scene");
const Host = @import("host").Host;
const level = @import("level.zig");
const Options = @import("options.zig").Options;
const Past = @import("past.zig").Past;
const Saver = @import("saved.zig").Saver;
const sumOf = @import("past.zig").sumOf;

/// Nanoseconds from one tick to the next.
const step = std.time.ns_per_s / net.rate;

pub const Match = struct {
    host: Host,
    server: net.Server,
    clock: net.Clock,
    /// When the next tick is due.
    next: i96,

    thread: ?std.Thread = null,
    over: std.atomic.Value(bool) = .init(false),

    tick_count: u32 = 0,
    /// Real nanoseconds, without the first second, which includes starting up.
    slowest_tick: i96 = 0,
    all_ticks: i96 = 0,
    /// Of the world after each tick. Two matches with the same sum were the same from the beginning to the end.
    sum: u64 = 0,

    /// For a check that keeps what goes wrong.
    past: ?*Past = null,
    /// Whether a moment that is played again went the same way as then, once that is known.
    goes_as_then: ?bool = null,

    /// For one that goes on another day.
    saver: ?Saver = null,

    options: Options,
    /// Holds the map of the level that is played.
    level: std.heap.ArenaAllocator,

    /// It must stay where it is until `end`.
    pub fn start(self: *Match, gpa: std.mem.Allocator, clock: net.Clock, options: Options) !void {
        self.* = .{
            .host = try .init(gpa, clock.io, options.game, options.patience()),
            .server = undefined,
            .clock = clock,
            .next = undefined,
            .options = options,
            .level = .init(gpa),
        };
        errdefer self.host.deinit();
        try level.enter(&self.host, options.map, options.world);
        options.describe(&self.host.shared.pieces);

        self.host.shared.is_exact = options.mode == .check;
        const any_that_is_free = 0;
        const usual: u16 = if (options.mode == .check) any_that_is_free else net.default_port;
        self.server = try .init(gpa, &self.host, clock, options.port orelse usual);
        self.server.tick_count = @intFromFloat(options.clock * net.rate);
        options.makeWorse(&self.server.wire);
        self.server.addBots(options.bots);
        if (options.moment) |moment| try moment.begin(&self.server);
        if (options.saved) |saved| try saved.begin(&self.server);
        if (options.save.len > 0) self.saver = try .init(gpa, clock.io, options.save);
        const is_first_time = options.moment == null;
        if (options.mode == .check and is_first_time and options.problems.len > 0) self.past = try .create(gpa);
        self.next = clock.now();
    }

    pub fn end(self: *Match) void {
        self.over.store(true, .release);
        if (self.thread) |thread| thread.join();
        if (self.past) |past| past.destroy();
        if (self.saver) |*saver| saver.end(&self.server) catch |reason| complain(reason);
        self.server.deinit();
        self.host.deinit();
        self.level.deinit();
    }

    /// Where players on this computer find it.
    pub fn address(self: *const Match) net.Address {
        return .{ .ip4 = .loopback(self.server.wire.ownPort()) };
    }

    /// From now on it plays on a thread of its own, so that drawing never slows it down.
    pub fn goOn(self: *Match) !void {
        self.thread = try std.Thread.spawn(.{}, run, .{self});
    }

    pub fn run(self: *Match) void {
        while (!self.over.load(.acquire)) {
            const time = self.clock.now();
            if (time < self.next) {
                std.Io.sleep(self.clock.io, .fromNanoseconds(self.next - time), .awake) catch return;
                continue;
            }
            // After a long stop, carry on from here instead of racing to catch up.
            if (time - self.next > std.time.ns_per_s) self.next = time;
            self.tick();
        }
    }

    /// Plays every tick that is due by now.
    pub fn catchUp(self: *Match) void {
        while (self.next <= self.clock.now()) self.tick();
    }

    fn tick(self: *Match) void {
        const began = net.realNow(self.clock.io);
        self.next += step;
        self.host.refresh();
        self.server.tick();
        if (self.past) |past| past.remember(&self.server);
        if (self.saver) |*saver| saver.follow(&self.server) catch |reason| complain(reason);
        const shared = self.host.shared;
        if (self.options.moment) |moment| {
            if (self.server.tick_count == moment.about.seen) self.goes_as_then = sumOf(shared) == moment.about.sum;
        }
        self.sum = std.hash.Wyhash.hash(self.sum, std.mem.sliceAsBytes(shared.kept[0..shared.kept_count]));
        if (self.host.shared.leaves_level != 0) self.goToNextLevel() catch |reason| {
            std.log.err("cannot go to the next level: {t}", .{reason});
            self.server.beginAgain();
        };
        self.measure(net.realNow(self.clock.io) - began);
    }

    fn complain(reason: anyerror) void {
        std.log.err("the match could not be saved: {t}", .{reason});
    }

    /// The same one again when there is no other.
    pub fn goToNextLevel(self: *Match) !void {
        const io = self.clock.io;
        var arena: std.heap.ArenaAllocator = .init(self.level.child_allocator);
        errdefer arena.deinit();
        const path = try level.after(arena.allocator(), io, self.options.map);
        const world = if (path.len > 0) try scene.readMap(arena.allocator(), io, path) else null;
        try level.enter(&self.host, path, world);

        self.options.map = path;
        self.options.world = world;
        self.level.deinit();
        self.level = arena;
        self.server.beginAgain();
    }

    fn measure(self: *Match, spent: i96) void {
        self.tick_count += 1;
        if (self.tick_count <= net.rate) return;
        self.slowest_tick = @max(self.slowest_tick, spent);
        self.all_ticks += spent;
    }
};
