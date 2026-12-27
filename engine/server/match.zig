const std = @import("std");
const Host = @import("host").Host;
const levels = @import("levels");
const net = @import("network");
const scene = @import("scene");
const Plan = @import("plan").Plan;
const Saver = @import("saved.zig").Saver;
const Server = @import("connections.zig").Server;

/// Nanoseconds from one tick to the next.
const step = std.time.ns_per_s / net.rate;

pub const Match = struct {
    host: Host,
    server: Server,
    clock: net.Clock,
    /// When the next tick is due.
    next: i96,

    /// The file of the level that is played. Nothing in a game without maps.
    map: []const u8 = "",
    world: ?scene.Map = null,
    /// Where further levels are.
    folders: []const u8,
    /// Holds both.
    level: std.heap.ArenaAllocator,

    match_count: u32 = 0,
    tick_count: u32 = 0,
    /// Real nanoseconds, without the first second, which includes starting up.
    slowest_tick: i96 = 0,
    all_ticks: i96 = 0,

    /// For one that goes on another day.
    saver: ?Saver = null,

    /// It must stay where it is until `end`.
    pub fn start(self: *Match, gpa: std.mem.Allocator, clock: net.Clock, plan: Plan) !void {
        const plays_by_itself = clock.played != null;
        self.* = .{
            .host = try .init(gpa, clock.io, plan.game, if (plays_by_itself) .of_checks else .of_players),
            .server = undefined,
            .clock = clock,
            .next = undefined,
            .folders = plan.levels,
            .level = .init(gpa),
        };
        errdefer self.host.deinit();
        errdefer self.level.deinit();
        self.host.shared.rules = try .of(plan.rules);
        try self.enter(plan.map);

        self.host.shared.is_exact = plays_by_itself;
        self.server = try .init(gpa, &self.host, clock, addressOf(plan));
        self.server.wire.pretend(plan.delay, plan.loss);
        self.server.tick_count = @intFromFloat(plan.clock * net.rate);
        self.server.addBots(plan.bots);
        if (plan.save.len > 0) self.saver = try .init(gpa, clock.io, plan);
        self.next = clock.now();
    }

    pub fn end(self: *Match) void {
        if (self.saver) |*saver| saver.end(&self.server) catch |reason| complain(reason);
        self.server.deinit();
        self.host.deinit();
        self.level.deinit();
    }

    /// Whoever plays alone needs no place that others can find.
    fn addressOf(plan: Plan) net.Address {
        const any_that_is_free = 0;
        if (plan.port) |port| return .{ .ip4 = .unspecified(port) };
        return .{ .ip4 = if (plan.owned) .loopback(any_that_is_free) else .unspecified(net.default_port) };
    }

    /// Where players on this computer find it.
    pub fn address(self: *const Match) net.Address {
        return .{ .ip4 = .loopback(self.server.wire.ownPort()) };
    }

    pub fn isDue(self: *const Match) bool {
        return self.next <= self.clock.now();
    }

    /// Waits until the next tick is due, and plays it.
    pub fn goOn(self: *Match) !void {
        const time = self.clock.now();
        if (time < self.next) try std.Io.sleep(self.clock.io, .fromNanoseconds(self.next - time), .awake);
        // After a long stop, carry on from here instead of racing to catch up.
        if (time - self.next > std.time.ns_per_s) self.next = time;
        self.tick();
        self.followGame();
    }

    pub fn tick(self: *Match) void {
        const began = net.realNow(self.clock.io);
        self.next += step;
        self.host.refresh();
        self.server.tick();
        if (self.saver) |*saver| saver.follow(&self.server) catch |reason| complain(reason);
        self.measure(net.realNow(self.clock.io) - began);
    }

    /// When the game has said that this level is over.
    pub fn followGame(self: *Match) void {
        if (self.host.shared.leaves_level == 0) return;
        self.goToNextLevel() catch |reason| std.log.err("cannot go to the next level: {t}", .{reason});
        self.server.beginAgain();
    }

    /// The same one again when there is no other.
    fn goToNextLevel(self: *Match) !void {
        var arena: std.heap.ArenaAllocator = .init(self.level.child_allocator);
        defer arena.deinit();
        try self.enter(try levels.after(arena.allocator(), self.clock.io, .{ .played = self.map, .others = self.folders }));
    }

    /// Nobody knows it before, but a check has to go the same way every time.
    fn luck(self: *const Match) !u32 {
        if (self.clock.played != null) return self.match_count;
        var number: u32 = undefined;
        try self.clock.io.randomSecure(std.mem.asBytes(&number));
        return number;
    }

    /// The level before is only given back once this one is there.
    fn enter(self: *Match, map: []const u8) !void {
        var arena: std.heap.ArenaAllocator = .init(self.level.child_allocator);
        errdefer arena.deinit();
        const path = try arena.allocator().dupe(u8, map);
        const world = if (path.len > 0) try levels.read(arena.allocator(), self.clock.io, path) else null;
        try levels.enter(&self.host, path, world);

        self.match_count += 1;
        self.host.shared.luck = try self.luck();
        self.level.deinit();
        self.level = arena;
        self.map = path;
        self.world = world;
    }

    fn complain(reason: anyerror) void {
        std.log.err("the match could not be saved: {t}", .{reason});
    }

    fn measure(self: *Match, spent: i96) void {
        self.tick_count += 1;
        if (self.tick_count <= net.rate) return;
        self.slowest_tick = @max(self.slowest_tick, spent);
        self.all_ticks += spent;
    }
};
