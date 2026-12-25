//! A match that plays by itself, with two real players over a real connection and any number of bots, and its pictures.
//! Its time passes only from picture to picture, so that a busy computer makes it slower, but never different.
const std = @import("std");
const math = @import("math");
const net = @import("network");
const draw = @import("renderer");
const png = @import("images").png;
const Input = @import("input").Input;
const Watch = @import("watch").Watch;
const water = @import("water");
const Blind = @import("blind.zig").Blind;
const Camera = @import("bridge").Camera;
const Card = @import("card.zig").Card;
const Evidence = @import("evidence.zig").Evidence;
const Hearing = @import("hearing.zig").Hearing;
const Sheet = @import("film.zig").Sheet;
const Look = @import("looks.zig").Look;
const Looks = @import("looks.zig").Looks;
const Match = @import("match.zig").Match;
const Options = @import("options.zig").Options;
const Player = @import("player.zig").Player;
const Recorder = @import("recorder.zig").Recorder;
const Things = @import("things.zig").Things;
const startRenderer = @import("picture.zig").startRenderer;
const lineUp = @import("poses.zig").lineUp;
const seconds = @import("time.zig").seconds;
const V3 = math.V3;

/// Nanoseconds from one picture to the next. No whole number of them fits into a tick, as on most screens.
const step_time = 10 * std.time.ns_per_ms;
const dt = seconds(step_time);

/// Pictures that a new place gets before anybody looks closely, and those whose times are then measured.
const settling = 60;
const measured = 40;
/// Pictures that others have begun may still be drawn while the first of ours are measured.
const left_by_others = 8;

pub const Session = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    options: Options,
    began: i96,
    now: i96,

    match: Match,
    players: [2]Player,
    /// Either there are pictures, or somebody looks at the bodies without them.
    renderer: ?draw.Renderer,
    blind: ?Blind,
    recorder: Recorder,
    card: ?Card,

    watch: Watch = .{},
    evidence: Evidence,
    things: Things,

    /// Where the first player looked from in the last picture, and how fast that moved, when it could be told.
    eye: ?struct { at: V3, speed: ?V3 = null } = null,
    /// Metres each player walked.
    walked: [2]f32 = @splat(0),
    /// What the GPU needed for each look.
    times: [Looks.most]draw.Times = undefined,
    look_count: usize = 0,
    /// When the present look began.
    look_began: f32 = 0,

    /// It must stay where it is until `end`.
    pub fn start(self: *Session, gpa: std.mem.Allocator, io: std.Io, options: Options) !void {
        const now = net.realNow(io);
        self.* = .{
            .gpa = gpa,
            .io = io,
            .options = options,
            .began = now,
            .now = now,
            .match = undefined,
            .players = undefined,
            .renderer = null,
            .blind = null,
            .recorder = undefined,
            .card = null,
            .evidence = .{ .gpa = gpa },
            .things = .{ .gpa = gpa },
        };
        const clock: net.Clock = .{ .io = io, .played = &self.now };

        try self.match.start(gpa, clock, options);
        errdefer self.match.end();
        for (&self.players) |*player| {
            try player.start(gpa, clock, options);
            player.client.prediction_error.measures = true;
        }
        errdefer for (&self.players) |*player| player.end();

        const hearing = try gpa.create(Hearing);
        errdefer gpa.destroy(hearing);
        try hearing.start(gpa, clock, self.players[0].host.shared, options.sounds);
        errdefer hearing.end();
        self.recorder = .{ .gpa = gpa, .hearing = hearing };

        if (options.blind) {
            self.blind = try .init(gpa, options.models);
            return;
        }
        self.renderer = try startRenderer(gpa, io, options, null);
        const renderer = &self.renderer.?;
        errdefer renderer.deinit();
        // Measurements on a strong GPU are compared with each other. A weak one is checked the way it will be played on.
        renderer.resolution.steady = renderer.gpu.strong;
        renderer.watch = &self.watch;
        try renderer.waitForPipelines(self.players[0].host.shared);
        self.card = try .open(io, options.turns, std.mem.sliceTo(&renderer.gpu.name, 0));
    }

    pub fn end(self: *Session) void {
        if (self.card) |card| card.close();
        if (self.renderer) |*renderer| renderer.deinit();
        if (self.blind) |*blind| blind.free();
        self.recorder.free();
        self.recorder.hearing.end();
        self.gpa.destroy(self.recorder.hearing);
        for (&self.players) |*player| player.end();
        self.match.end();
        self.evidence.free();
        self.things.free();
    }

    pub fn play(self: *Session) !void {
        var looks: Looks = .of(&self.options);
        const first = looks.next().?;
        while (self.time() < self.options.seconds) try self.step(first);
        if (self.renderer == null) return;
        if (self.options.film) |_| return self.film(first);

        try self.lookClosely(first);
        while (looks.next()) |look| {
            self.look_began = self.time();
            for (0..settling) |_| try self.step(look);
            try self.lookClosely(look);
        }
    }

    /// Goes on playing until the sheet is full.
    fn film(self: *Session, look: Look) !void {
        const renderer = &self.renderer.?;
        const targets = &renderer.targets;
        var sheet: Sheet = try .init(self.gpa, self.options.film.?, targets.width, targets.height);
        defer sheet.free();

        const first = self.time();
        while (!sheet.isFull()) {
            try self.step(look);
            if (!sheet.wants(self.time() - first)) continue;
            const pixels = try renderer.picture(self.gpa);
            defer self.gpa.free(pixels);
            sheet.add(pixels);
        }
        try sheet.save(self.io, self.options.picture);
    }

    /// Seconds played.
    pub fn time(self: *const Session) f32 {
        return seconds(self.now - self.began);
    }

    fn step(self: *Session, look: Look) !void {
        if (self.card) |card| try card.share();
        defer if (self.card) |card| card.leave();
        try self.playOn(look);
    }

    fn playOn(self: *Session, look: Look) !void {
        const ready = if (self.renderer) |*renderer| (try renderer.wait()).? else null;
        self.now += step_time;
        self.match.catchUp();
        for (&self.players, 0..) |*player, i| self.walk(player, i);

        const shared = self.players[0].host.shared;
        if (look.pose.len > 0) if (look.eye) |eye| lineUp(shared, eye, look.pose);
        self.watch.second = self.time();
        const eye = self.placeOfEye(look);
        if (self.renderer) |*renderer| try self.players[0].draw(renderer, ready.?, eye, self.time());
        if (self.blind) |*blind| try blind.look(eye orelse shared.camera, shared, &self.watch, self.time());
        self.recorder.hearing.show(eye orelse shared.camera);
        try self.recorder.listenUntil(self.time());

        self.lookForJumps();
        try self.things.look(shared, &self.watch, dt);
        water.examine(&shared.pieces.water, shared.clock_ahead, &self.watch);
        const renderer = if (self.renderer) |*known| known else return;
        // A film shows whatever was drawn last, and that must not be a problem from close by.
        const wants_evidence = self.options.problems.len > 0 and self.options.film == null;
        if (wants_evidence and self.evidence.isNeeded(&self.watch)) try self.evidence.collect(&self.watch, renderer, shared, self.time());
    }

    /// Nothing when it looks through the eyes of the player.
    fn placeOfEye(self: *const Session, look: Look) ?Camera {
        var eye = look.eye orelse return null;
        const way = self.options.fly * (self.time() - self.look_began);
        eye.position = @as(V3, eye.position) + math.aim(eye.yaw, 0) * math.splat(way);
        eye.yaw += self.options.swing(self.time());
        return eye;
    }

    /// What a player sees must move smoothly, whatever the server says.
    fn lookForJumps(self: *Session) void {
        const at: V3 = self.players[0].host.shared.camera.position;
        const last = self.eye;
        self.eye = .{ .at = at };

        const before = last orelse return;
        const was_placed_elsewhere = math.length(at - before.at) >= 1;
        if (was_placed_elsewhere) return;

        const speed = (at - before.at) / math.splat(dt);
        self.eye.?.speed = speed;
        const jumped = math.length(speed - (before.speed orelse return)) * dt;
        _ = self.watch.look(.{ .what = "the view jumps", .amount = jumped, .limit = 0.15, .at = at, .who = 0 });
    }

    fn walk(self: *Session, player: *Player, number: usize) void {
        const shared = player.host.shared;
        const from: V3 = shared.camera.position;
        var stand = if (number == 0) self.options.stand else null;
        if (stand) |*hands| hands.yaw += self.options.swing(self.time());
        const hands = if (stand) |hands| pressedAgain(hands, self.time()) else net.bots.circle(number, from, self.time(), shared.asked_keys);
        player.advance(hands, dt);

        const distance = math.length(@as(V3, shared.camera.position) - from);
        const was_placed_elsewhere = distance >= 1;
        if (!was_placed_elsewhere) self.walked[number] += distance;
    }

    /// Measures what a look costs while nobody else draws, and takes its picture.
    fn lookClosely(self: *Session, look: Look) !void {
        try self.renderer.?.waitForPipelines(self.players[0].host.shared);
        {
            if (self.card) |card| try card.takeAlone();
            defer if (self.card) |card| card.leaveAlone();
            try self.measure(look);
        }
        self.look_count += 1;
        try self.photograph(look);
    }

    fn measure(self: *Session, look: Look) !void {
        var all: draw.Times = .{};
        for (0..left_by_others) |_| try self.playOn(look);
        for (0..measured) |_| {
            try self.playOn(look);
            all.add(self.renderer.?.times);
        }
        self.times[self.look_count] = all.dividedBy(measured);
    }

    fn photograph(self: *Session, look: Look) !void {
        const path = self.options.picture;
        if (path.len == 0) return;
        const renderer = &self.renderer.?;
        const pixels = try renderer.picture(self.gpa);
        defer self.gpa.free(pixels);

        var name: [1024]u8 = undefined;
        try png.write(self.gpa, self.io, try look.fileOf(&name, path), pixels, renderer.targets.width, renderer.targets.height);
    }
};

/// Some things only happen when a key goes down.
fn pressedAgain(hands: Input, time: f32) Input {
    var result = hands;
    if (@mod(time, 1) > 0.9) result.keys = 0;
    return result;
}
