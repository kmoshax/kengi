const std = @import("std");
const net = @import("network");
const levels = @import("levels");
const Camera = @import("bridge").Camera;
const Client = @import("connection.zig").Client;
const Host = @import("host").Host;
const Input = @import("input").Input;
const Keys = @import("input").Keys;
const Ready = @import("renderer").Ready;
const Renderer = @import("renderer").Renderer;
const Options = @import("options.zig").Options;

/// Someone who plays, here or on another computer: its own copy of the game, and its connection.
pub const Player = struct {
    gpa: std.mem.Allocator,
    clock: net.Clock,
    host: Host,
    client: Client = undefined,
    /// `open` runs the game, `enter` puts it into the level, and `join` lets it play with others. When the match goes on in another level,
    /// it has to `leave` this one, and then enters and joins again.
    state: enum { nowhere, open, left, inside, joined } = .nowhere,
    /// Ticks of time that has passed and was not played yet, less than one.
    ahead: f32 = 0,
    /// What went to something over the picture. None of it reaches the match until it is let go.
    taken: Keys = .{},
    /// Steps of the mouse wheel that no tick has used yet.
    wheel: i8 = 0,
    /// Of the picture that is drawn, in pixels.
    size: [2]f32,
    /// Somebody else, through whose eyes the picture is seen.
    through: ?u32 = null,

    /// All of it, when nobody looks meanwhile.
    pub fn start(self: *Player, gpa: std.mem.Allocator, clock: net.Clock, options: Options, server: net.Address) !void {
        try self.open(gpa, clock, options);
        errdefer self.end();
        try self.enter(options);
        self.join(server, .playing);
        self.host.shared.loaded = 1;
        self.host.shared.matches.state = .here;
    }

    /// It must stay where it is until `end`. From now on the game can say what is over the picture.
    pub fn open(self: *Player, gpa: std.mem.Allocator, clock: net.Clock, options: Options) !void {
        self.* = .{
            .gpa = gpa,
            .clock = clock,
            .host = try .init(gpa, clock.io, options.game, if (clock.played == null) .of_players else .of_checks),
            .size = .{ @floatFromInt(options.size.width), @floatFromInt(options.size.height) },
        };
        const shared = self.host.shared;
        shared.pieces.people.model_count = Options.countOf(options.characters);
        shared.pieces.shapes.count = Options.countOf(options.shapes);
        options.content.lettering.tell(shared);
        options.content.album.tell(shared);
        shared.matches.level_count = @intCast(options.content.levels.len);
        @memcpy(shared.matches.levels[0..options.content.levels.len], options.content.levels);
        shared.settings.take(options.content.settings);
        if (options.map.len > 0) shared.level = try .of(options.map);
        self.state = .open;
    }

    pub fn enter(self: *Player, options: Options) !void {
        try levels.enter(&self.host, options.map, options.content.world);
        if (self.state == .left) {
            self.client.beginAgain();
        } else {
            self.client = try .init(self.gpa, &self.host, self.clock, options.content.who);
            self.client.wire.pretend(options.delay, options.loss);
        }
        self.state = .inside;
    }

    pub fn leave(self: *Player) void {
        if (self.state == .joined) self.client.sayGoodbye();
        self.state = .left;
    }

    pub fn join(self: *Player, server: net.Address, how: enum { playing, watching }) void {
        self.client.expect(server, how == .playing);
        self.state = .joined;
    }

    pub fn end(self: *Player) void {
        if (self.state == .nowhere) return;
        if (self.state != .open) self.client.deinit();
        self.host.deinit();
        self.state = .nowhere;
    }

    /// The name of the level where the match goes on, if it has left this one.
    pub fn nextLevel(self: *const Player) ?[]const u8 {
        return if (self.state == .joined and self.client.state == .moved) self.client.level.whole() else null;
    }

    /// Whether the world of the server has come.
    pub fn sees(self: *const Player) bool {
        return self.state == .joined and self.client.state == .playing and self.client.newest > 0;
    }

    pub fn hasLost(self: *const Player) bool {
        return self.state == .joined and (self.client.state == .refused or self.client.state == .lost);
    }

    /// Everything between two pictures. `dt` is real time in seconds.
    pub fn advance(self: *Player, input: Input, dt: f32) void {
        self.host.refresh();
        self.host.shared.hands = input;
        if (self.state == .joined) self.play(self.meantFor(input), dt);
        self.host.shared.picture_dt = dt;
        self.host.shared.picture_size = self.size;
        self.host.shared.through = self.through orelse self.host.shared.me;
        self.host.call(.view);
    }

    /// What of it is for the match. Whoever is busy with something over the picture stands there and looks where they looked, and nobody plays
    /// before they see where.
    fn meantFor(self: *Player, input: Input) Input {
        if (self.host.shared.loaded < 1) return .{};
        const wishes = &self.host.shared.wishes;
        self.taken = if (wishes.takes_hands) input.keys else self.taken.either(wishes.takes_keys).both(input.keys);
        if (wishes.takes_hands) return .{ .yaw = input.yaw, .pitch = input.pitch };
        var meant = input;
        meant.keys = wishes.swaps.meaningOf(input.keys.without(self.taken));
        return meant;
    }

    fn play(self: *Player, input: Input, dt: f32) void {
        self.client.receive();
        self.ahead += @min(dt, 0.25) * net.rate * self.client.pace();
        self.wheel +|= input.wheel;
        while (self.ahead >= 1) : (self.ahead -= 1) {
            var hands = input;
            hands.wheel = self.wheel;
            hands.said = self.host.shared.sayings.next();
            self.wheel = 0;
            self.client.tick(hands);
        }
        self.client.show(dt, self.ahead);
    }

    pub fn draw(self: *Player, renderer: *Renderer, ready: Ready, eye: ?Camera, time: f32) !void {
        try renderer.draw(ready, eye orelse self.host.shared.camera, self.host.shared, time);
        self.size = .{ @floatFromInt(renderer.targets.width), @floatFromInt(renderer.targets.height) };
    }
};
