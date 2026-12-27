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
const Crowd = @import("bridge").Crowd;
const Shared = @import("bridge").Shared;
const Card = @import("card.zig").Card;
const Companion = @import("companion.zig").Companion;
const Company = @import("people").Company;
const Evidence = @import("evidence.zig").Evidence;
const Sheet = @import("film.zig").Sheet;
const Look = @import("looks.zig").Look;
const Looks = @import("looks.zig").Looks;
const Moment = @import("moment.zig").Moment;
const until_all_are_there = @import("moment.zig").until_all_are_there;
const Past = @import("past.zig").Past;
const sumOf = @import("past.zig").sumOf;
const Recorder = @import("recorder.zig").Recorder;
const Things = @import("things.zig").Things;
const Trial = @import("trial.zig").Trial;
const lineUp = @import("poses.zig").lineUp;
const client = @import("client");
const Beginning = client.Beginning;
const Files = client.Files;
const Hearing = client.Hearing;
const Options = client.Options;
const Player = client.Player;
const Start = client.Start;
const seconds = client.seconds;
const Match = @import("server").Match;
const Plan = @import("server").Plan;
const bots = @import("server").bots;
const V3 = math.V3;

/// Nanoseconds from one picture to the next. No whole number of them fits into a tick, as on most screens.
const step_time = 10 * std.time.ns_per_ms;
const dt = seconds(step_time);

/// Pictures that a new place gets before anybody looks closely, and those whose times are then measured.
const settling = 60;
const measured = 40;
/// Pictures that others have begun may still be drawn while the first of ours are measured.
const left_by_others = 8;

/// No part of the start takes so many seconds, even on a busy computer.
const longest_step = 180;

/// What was asked for: of the players, of the match, and of the check. A moment that is played again comes from a file.
pub const Wanted = struct { options: *Options, plan: Plan, trial: *const Trial, moment: ?Moment };

pub const Session = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    options: *Options,
    plan: Plan,
    trial: *const Trial,
    moment: ?Moment,
    /// When the match began, and what time it is there.
    began: i96,
    now: i96,

    match: Match,
    /// For a check that keeps what goes wrong.
    past: ?*Past = null,
    /// Of the world after each tick. Two matches with the same sum were the same from the beginning to the end.
    sum: u64 = 0,
    /// Whether a moment that is played again went the same way as then, once that is known.
    goes_as_then: ?bool = null,
    players: [2]Player,
    /// Either there are pictures, or somebody looks at the bodies without them.
    renderer: ?draw.Renderer,
    blind: ?Blind,
    recorder: Recorder,
    card: ?Card,

    opening: Start = undefined,
    beginning: Beginning,
    has_changed: bool = false,
    /// Whether everybody goes on as in the moment that is played again.
    has_given_bodies: bool = false,
    /// Since the server's last tick, without the first one.
    pictures_in_tick: u32 = 0,
    /// Seconds of pictures before the match began.
    opened_in: f32 = 0,
    watch: Watch = .{},
    evidence: Evidence,
    /// Whether a photograph of a fault is on the screen, and not what the player sees.
    shows_photograph: bool = false,
    companion: ?Companion,
    things: Things,

    /// Where the first player looked from in the last picture, and how fast that moved, when it could be told.
    eye: ?struct { at: V3, speed: ?V3 = null } = null,
    /// Pictures of the world so far. Whoever plays in a window sees the first `Start.settling` of them behind a curtain.
    seen: u32 = 0,
    /// How much of what each player pressed the server could not use.
    missed: [2]u32 = @splat(0),
    /// Metres each player walked.
    walked: [2]f32 = @splat(0),
    /// What the GPU needed for each look.
    times: [Looks.most]draw.Measured = undefined,
    look_count: usize = 0,
    /// When the present look began.
    look_began: f32 = 0,

    /// It must stay where it is until `end`. `files` have not been read yet.
    pub fn start(self: *Session, gpa: std.mem.Allocator, io: std.Io, wanted: Wanted, files: *Files, began: i96) !void {
        const trial = wanted.trial;
        self.* = .{
            .gpa = gpa,
            .io = io,
            .options = wanted.options,
            .plan = wanted.plan,
            .trial = trial,
            .moment = wanted.moment,
            .began = began,
            .now = began,
            .match = undefined,
            .players = undefined,
            .renderer = null,
            .blind = null,
            .recorder = undefined,
            .card = null,
            .beginning = .{ .began = began },
            .evidence = .{ .gpa = gpa },
            .companion = if (trial.beside) |slot| .{ .slot = slot } else null,
            .things = .{ .gpa = gpa },
        };
        const hearing = try gpa.create(Hearing);
        errdefer gpa.destroy(hearing);
        self.recorder = .{ .gpa = gpa, .hearing = hearing };

        if (trial.blind) try self.startBlind(files) else try self.startSeeing(files);
        self.began = self.now;
        self.players[0].through = trial.through;
        for (&self.players) |*player| player.client.prediction_error.measures = trial.through == null;
    }

    fn clock(self: *Session) net.Clock {
        return .{ .io = self.io, .played = &self.now };
    }

    /// Another person at another computer, who has chosen nothing.
    fn optionsOfSecond(self: *const Session) Options {
        var options = self.options.*;
        options.content.who = 2;
        options.content.settings = "";
        return options;
    }

    fn startBlind(self: *Session, files: *Files) !void {
        const options = self.options;
        try files.read();
        try self.startMatch();
        errdefer self.endMatch();
        try self.players[0].start(self.gpa, self.clock(), options.*, self.match.address());
        errdefer self.players[0].end();
        try self.players[1].start(self.gpa, self.clock(), self.optionsOfSecond(), self.match.address());
        errdefer self.players[1].end();
        try self.recorder.hearing.start(self.gpa, self.clock(), self.players[0].host.shared, options.*);
        errdefer self.recorder.hearing.end();
        self.blind = try .init(self.gpa, self.io, options.content.models);
    }

    fn startMatch(self: *Session) !void {
        try self.match.start(self.gpa, self.clock(), self.plan);
        errdefer self.match.end();
        if (self.moment) |moment| return moment.begin(&self.match.server);
        if (self.trial.problems.len > 0) self.past = try .create(self.gpa);
    }

    fn endMatch(self: *Session) void {
        if (self.past) |past| past.destroy();
        self.match.end();
    }

    /// Plays every tick that is due by now.
    fn catchUp(self: *Session) void {
        while (self.match.isDue()) {
            self.match.tick();
            self.remember();
            self.match.followGame();
        }
    }

    fn remember(self: *Session) void {
        const shared = self.match.host.shared;
        if (self.past) |past| past.remember(&self.match.server);
        if (self.moment) |moment| {
            if (self.match.server.tick_count == moment.about.seen) self.goes_as_then = sumOf(shared) == moment.about.sum;
        }
        self.sum = std.hash.Wyhash.hash(self.sum, std.mem.sliceAsBytes(shared.kept[0..shared.kept_count]));
    }

    /// The first player starts as everybody does who plays in a window.
    fn startSeeing(self: *Session, files: *Files) !void {
        const options = self.options;
        self.renderer = try client.startRenderer(self.gpa, self.io, options.*, null);
        const renderer = &self.renderer.?;
        errdefer renderer.deinit();
        // Measurements on a strong GPU are compared with each other. A weak one is checked the way it will be played on.
        renderer.resolution.steady = renderer.gpu.strong;
        self.card = try .open(self.io, self.trial.turns, std.mem.sliceTo(&renderer.gpu.name, 0));
        errdefer self.card.?.close();

        try self.startMatch();
        errdefer self.endMatch();
        self.opening = .{
            .gpa = self.gpa,
            .clock = self.clock(),
            .options = options,
            .files = files,
            .renderer = renderer,
            .player = &self.players[0],
            .hearing = self.recorder.hearing,
            .server = self.match.address(),
        };
        try self.opening.begin();
        errdefer self.opening.end();
        try self.watchOpening(self.trial.opening);

        try self.players[1].start(self.gpa, self.clock(), self.optionsOfSecond(), self.match.address());
        renderer.watch = &self.watch;
    }

    /// The match has no time of its own yet, but the pictures do, because people have to wait for them. Once somebody has joined it has,
    /// and then both wait for what the GPU is not ready to draw. So the match is the same, however long that takes.
    fn watchOpening(self: *Session, path: []const u8) !void {
        const opening = &self.opening;
        const renderer = &self.renderer.?;
        const player = &self.players[0];
        var sheet: Sheet = try .init(self.gpa, .{ .count = 30, .gap = 0.4 }, renderer.targets.width, renderer.targets.height);
        defer sheet.free();

        var last = self.beginning.began;
        var present = opening.step;
        var step_began = last;
        while (opening.step != .done) {
            if (opening.step != present) present, step_began = .{ opening.step, last };
            if (seconds(last - step_began) > longest_step) return opening.tellWhatIsMissing();

            // More pictures than a screen shows would only keep the computer from loading.
            const early = last + step_time - net.realNow(self.io);
            if (early > 0 and opening.step != .joining) try std.Io.sleep(self.io, .fromNanoseconds(early), .awake);

            const ready = (try renderer.wait()).?;
            const now = net.realNow(self.io);
            try opening.goOn();
            const has_match = opening.step == .joining or opening.step == .done;
            const waits = has_match and !renderer.isComplete();
            if (has_match and !waits) {
                self.now += step_time;
                self.catchUp();
            }
            const passed = if (waits) 0 else if (has_match) dt else seconds(now - last);
            self.opened_in += passed;
            if (opening.hasGame()) {
                player.advance(.{}, passed);
                try player.draw(renderer, ready, null, self.opened_in);
            } else try renderer.drawNothing(ready);
            last = now;
            self.beginning.sawPicture(net.realNow(self.io), !opening.hasSomethingToShow());

            const wants = path.len > 0 and sheet.wants(seconds(now - self.beginning.began));
            if (wants) try self.addTo(&sheet);
        }
        if (path.len > 0) try sheet.save(self.io, path);
        try self.waitForFinest();
    }

    /// People play while materials become finer. Here every picture has to be as good as the next one.
    fn waitForFinest(self: *Session) !void {
        const renderer = &self.renderer.?;
        while (!renderer.isFinest()) {
            const ready = (try renderer.wait()).?;
            self.players[0].advance(.{}, 0);
            try self.players[0].draw(renderer, ready, null, self.opened_in);
            self.beginning.finest = net.realNow(self.io) - self.beginning.began;
        }
    }

    fn addTo(self: *Session, sheet: *Sheet) !void {
        const pixels = try self.renderer.?.picture(self.gpa);
        defer self.gpa.free(pixels);
        sheet.add(pixels);
    }

    pub fn end(self: *Session) void {
        if (self.card) |card| card.close();
        if (self.renderer) |*renderer| renderer.deinit();
        if (self.blind) |*blind| blind.free();
        self.recorder.free();
        self.recorder.hearing.end();
        self.gpa.destroy(self.recorder.hearing);
        for (&self.players) |*player| player.end();
        self.endMatch();
        self.evidence.free();
        self.things.free();
    }

    pub fn play(self: *Session) !void {
        var looks: Looks = .of(self.trial);
        const first = looks.next().?;
        while (!self.isOver()) try self.step(first);
        if (self.renderer == null) return;
        if (self.trial.film) |_| return self.film(first);

        try self.lookClosely(first);
        while (looks.next()) |look| {
            self.look_began = self.time();
            for (0..settling) |_| try self.step(look);
            try self.lookClosely(look);
        }
    }

    /// Whether it is time to look at everything once more, and to film.
    fn isOver(self: *const Session) bool {
        const moment = self.moment orelse return self.time() >= self.trial.seconds;
        return moment.isOver(self.match.server.tick_count, self.trial.film != null);
    }

    /// Goes on playing until the sheet is full.
    fn film(self: *Session, look: Look) !void {
        const renderer = &self.renderer.?;
        const targets = &renderer.targets;
        var sheet: Sheet = try .init(self.gpa, self.trial.film.?, targets.width, targets.height);
        defer sheet.free();

        const first = self.time();
        while (!sheet.isFull()) {
            try self.step(look);
            if (!sheet.wants(self.time() - first)) continue;
            try self.addTo(&sheet);
        }
        try sheet.save(self.io, self.trial.picture);
    }

    /// Seconds played.
    pub fn time(self: *const Session) f32 {
        return seconds(self.now - self.began);
    }

    /// Does as if the game had said that the match is over.
    fn leaveLevel(self: *Session) void {
        self.has_changed = true;
        self.match.host.shared.leaves_level = 1;
    }

    /// Both players follow, and the match waits for them.
    fn followLevel(self: *Session) !void {
        const renderer = if (self.renderer) |*renderer| renderer else return error.NoPictures;
        renderer.watch = null;
        while (self.players[0].nextLevel() == null or self.players[1].nextLevel() == null) {
            self.now += step_time;
            self.catchUp();
            for (&self.players) |*player| player.advance(.{}, dt);
        }

        self.beginning = .{ .began = net.realNow(self.io) };
        try self.opening.follow(self.players[0].nextLevel().?);
        try self.watchOpening(self.trial.opening);
        self.players[1].leave();
        try self.players[1].enter(self.options.*);
        self.players[1].join(self.match.address(), .playing);
        self.eye = null;
        self.seen = 0;
        self.things.forget();
        renderer.watch = &self.watch;
    }

    fn step(self: *Session, look: Look) !void {
        const has_to_change = self.trial.change > 0 and self.time() > self.trial.change and !self.has_changed;
        if (has_to_change) self.leaveLevel();
        if (self.players[0].nextLevel() != null) try self.followLevel();
        if (self.card) |card| try card.share();
        defer if (self.card) |card| card.leave();
        try self.playOn(look);
    }

    fn playOn(self: *Session, look: Look) !void {
        const ready = if (self.renderer) |*renderer| (try renderer.wait()).? else null;
        try self.keepScreen();
        self.now += step_time;
        const tick_before = self.match.server.tick_count;
        self.catchUp();
        const tick = self.match.server.tick_count;
        self.pictures_in_tick = if (tick == tick_before) self.pictures_in_tick + 1 else 0;
        if (self.has_given_bodies) self.players[0].client.has_to_show = self.moment.?.showingIn(tick, self.pictures_in_tick);
        for (&self.players, 0..) |*player, i| self.walk(player, i);

        const shared = self.players[0].host.shared;
        if (look.pose.len > 0) if (look.eye) |eye| lineUp(shared, eye, look.pose);
        self.watch.second = self.time();
        const eye = self.placeOfEye(look);
        if (self.renderer) |*renderer| try self.players[0].draw(renderer, ready.?, eye, self.opened_in + self.time());
        if (self.blind) |*blind| try blind.look(eye orelse shared.camera, shared, &self.watch, self.time());
        self.recorder.hearing.show(eye orelse shared.camera);
        try self.recorder.listenUntil(self.time());

        self.lookForJumps();
        self.lookForWhatIsMissing(shared);
        try self.things.look(shared, &self.watch, dt);
        water.examine(&shared.pieces.water, shared.clock_ahead, &self.watch);
        if (self.past) |past| try past.keepFaults(&self.watch, &self.match.server, self.options.delay);
        try self.lookAtFaults(shared);
        try self.rememberBodies();
    }

    fn rememberBodies(self: *Session) !void {
        const company = self.everybody() orelse return;
        const tick = self.match.server.tick_count;
        if (self.moment) |moment| if (!self.has_given_bodies and tick >= moment.about.begins + until_all_are_there) {
            self.has_given_bodies = true;
            moment.giveBodies(company);
        };
        const past = self.past orelse return;
        past.rememberLook(.{ .tick = tick, .picture = self.pictures_in_tick, .showing = self.players[0].client.showing });
        try past.rememberBodies(tick, company);
    }

    /// The bodies in the picture of the first player. Nobody in a game that has no people.
    fn everybody(self: *Session) ?*Company {
        if (self.blind) |*blind| return &blind.company;
        const crowd = if (self.renderer.?.pieces.people.crowd) |*crowd| crowd else return null;
        return &crowd.company;
    }

    /// Before anything else is drawn over what the player saw.
    fn keepScreen(self: *Session) !void {
        const shows_photograph = self.shows_photograph;
        self.shows_photograph = false;
        if (shows_photograph or !self.wantsEvidence()) return;
        if (self.evidence.isNeeded(&self.watch, .in_the_picture)) try self.evidence.keepScreen(&self.watch, &self.renderer.?);
    }

    fn lookAtFaults(self: *Session, shared: *Shared) !void {
        if (!self.wantsEvidence() or !self.evidence.isNeeded(&self.watch, .from_close_by)) return;
        try self.evidence.lookClosely(&self.watch, &self.renderer.?, shared, self.opened_in + self.time());
        self.shows_photograph = true;
    }

    /// A film shows whatever was drawn last, and that must not be a problem from close by.
    fn wantsEvidence(self: *const Session) bool {
        return self.renderer != null and self.trial.problems.len > 0 and self.trial.film == null;
    }

    /// Nothing when it looks through the eyes of the player.
    fn placeOfEye(self: *Session, look: Look) ?Camera {
        const shared = self.players[0].host.shared;
        if (self.companion) |*companion| if (companion.camera(shared)) |camera| {
            shared.leaveEye();
            return camera;
        };
        var eye = look.eye orelse return null;
        const way = self.trial.fly * (self.time() - self.look_began);
        eye.position = @as(V3, eye.position) + math.aim(eye.yaw, 0) * math.splat(way);
        eye.yaw += self.trial.swing(self.time());
        return eye;
    }

    /// What a player sees must move smoothly, whatever the server says. A camera that goes around something moves as that does.
    fn lookForJumps(self: *Session) void {
        if (self.players[0].sees()) self.seen += 1;
        if (self.seen <= Start.settling) return;

        const camera = self.players[0].host.shared.camera;
        const at = @as(V3, camera.position) + math.aim(camera.yaw, camera.pitch) * math.splat(camera.arm);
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
        const hands = self.handsOf(player, number);
        self.excuse(player, number);
        player.advance(hands, dt);

        const distance = math.length(@as(V3, shared.camera.position) - from);
        const was_placed_elsewhere = distance >= 1;
        if (!was_placed_elsewhere) self.walked[number] += distance;
    }

    fn handsOf(self: *const Session, player: *const Player, number: usize) Input {
        const joined = &player.client;
        if (self.moment) |moment| if (moment.script().at(joined.nextTick(), joined.slot)) |hands| return hands;

        const asked = player.host.shared.asked_keys;
        const standing: ?Input = if (self.trial.stand) |stand| stand.hands else null;
        var hands = (if (number == 0) standing else null) orelse return bots.stroll(number, self.time(), asked);
        hands.yaw += self.trial.swing(self.time());
        hands = pressedAgain(hands, self.time());
        for (self.trial.press.all()) |press| if (press.isDown(self.time())) hands.keys.add(press.key);
        return hands;
    }

    /// A slow computer or a bad connection delivers too late what a player does. What follows from that is no mistake of ours.
    fn excuse(self: *Session, player: *Player, number: usize) void {
        const missed = self.match.server.players[player.client.slot].missed;
        if (missed == self.missed[number]) return;
        self.missed[number] = missed;
        player.client.prediction_error.excuse(&player.host);
    }

    /// Whether everything that the game wanted to draw is in the picture.
    fn lookForWhatIsMissing(self: *Session, shared: *const Shared) void {
        inline for (comptime std.enums.values(Crowd)) |crowd| {
            const count: f32 = @floatFromInt(shared.left_out[@backingInt(crowd)]);
            const what = @tagName(crowd) ++ " find no place in the picture";
            _ = self.watch.look(.{ .what = what, .amount = count, .limit = 0, .at = shared.camera.position, .who = 0, .seen = .in_the_picture });
        }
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
        for (0..left_by_others) |_| try self.playOn(look);
        var times: [measured]draw.Times = undefined;
        for (&times) |*one| {
            try self.playOn(look);
            one.* = self.renderer.?.times;
        }
        self.times[self.look_count] = .of(&times);
    }

    fn photograph(self: *Session, look: Look) !void {
        const path = self.trial.picture;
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
    if (@mod(time, 1) > 0.9) result.keys = .{};
    return result;
}
