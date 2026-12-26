//! From an empty window to a match that somebody plays. The game can draw over the picture after a moment, and everything that takes long
//! happens beside the pictures: files are read, the driver makes its pipelines, and the world comes to the GPU one thing after the other.
const std = @import("std");
const net = @import("network");
const Beside = @import("work.zig").Beside;
const Files = @import("files.zig").Files;
const level = @import("level.zig");
const Hearing = @import("hearing.zig").Hearing;
const Match = @import("match.zig").Match;
const Options = @import("options.zig").Options;
const Player = @import("player.zig").Player;
const Renderer = @import("renderer").Renderer;
const prepareScans = @import("scans.zig").prepareScans;
const worldOf = @import("picture.zig").worldOf;
const seconds = @import("time.zig").seconds;

pub const Start = struct {
    gpa: std.mem.Allocator,
    clock: net.Clock,
    options: *Options,
    files: *Files,
    renderer: *Renderer,
    player: *Player,
    hearing: *Hearing,
    /// Nothing when it runs on another computer.
    match: ?*Match,

    step: Step = .opening,
    is_reading: bool = false,
    has_hearing: bool = false,
    has_match: bool = false,
    /// Pictures of the whole world so far.
    whole: u32 = 0,

    opening: Beside(Start, void, openGame) = .{},
    reading: Beside(Files, void, Files.read) = .{},
    following: Beside(Files, void, Files.readLevel) = .{},
    tuning: Beside(Start, void, startHearing) = .{},
    hosting: Beside(Start, void, startMatch) = .{},
    preparing: Beside(Start, void, makeReady) = .{},

    /// What everybody waits for now. While `joining`, time has to pass for the match too.
    const Step = enum { opening, reading, preparing, drawing, joining, done };

    /// Light needs so many pictures to find its way around the world.
    pub const settling = 30;

    /// Nothing that it was given may move until `end`.
    pub fn begin(self: *Start) !void {
        self.player.state = .nowhere;
        try self.opening.start(self);
    }

    /// Whatever has begun is finished first. Afterwards the player, the hearing and the match belong to whoever gave them.
    pub fn end(self: *Start) void {
        _ = self.opening.wait() catch {};
        _ = self.reading.wait() catch {};
        _ = self.following.wait() catch {};
        _ = self.preparing.wait() catch {};
        if (self.tuning.wait() catch null) |_| self.has_hearing = true;
        if (self.hosting.wait() catch null) |_| self.has_match = true;

        if (self.has_match) self.match.?.end();
        if (self.has_hearing) self.hearing.end();
        self.player.end();
    }

    /// Between two pictures. It takes what is done, and begins what that makes possible.
    pub fn goOn(self: *Start) !void {
        // Reading keeps the whole computer busy, so whatever can be seen first has to be ready before.
        if (!self.is_reading and self.renderer.flats.areMade()) {
            self.is_reading = true;
            try self.reading.start(self.files);
        }
        if (self.files.takePicture()) |picture| {
            defer picture[1].free(self.gpa);
            try self.renderer.hang(picture[0], picture[1]);
        }
        if (try self.tuning.take()) |_| self.has_hearing = true;
        if (try self.hosting.take()) |_| self.has_match = true;

        switch (self.step) {
            .opening => if (try self.opening.take()) |_| {
                try self.tuning.start(self);
                self.step = .reading;
            },
            .reading => if (try self.reading.take() orelse try self.following.take()) |_| {
                try self.player.enter(self.options.*);
                try self.preparing.start(self);
                if (self.match != null and !self.has_match) try self.hosting.start(self);
                self.step = .preparing;
            },
            .preparing => if (try self.preparing.take()) |_| {
                try self.renderer.show(worldOf(self.gpa, self.clock.io, self.options.*));
                self.step = .drawing;
            },
            .drawing => if (self.renderer.isComplete() and self.files.arePicturesTaken() and self.isMatchThere() and self.has_hearing) {
                self.player.join(try self.server());
                self.step = .joining;
            },
            .joining => {
                self.whole = if (self.player.sees() and self.renderer.isComplete()) self.whole + 1 else 0;
                if (self.whole > settling) self.step = .done;
            },
            .done => {},
        }
        if (self.step != .opening) self.player.host.shared.loaded = self.share();
    }

    /// The match has gone on in another level, so this computer has to follow. Whoever hears has to rest meanwhile.
    pub fn follow(self: *Start, name: []const u8) !void {
        const file = try level.named(self.clock.io, self.options.map, name);
        try self.files.expectLevel(file.whole());
        self.player.leave();
        self.renderer.hide();
        self.player.host.shared.level = file;
        self.player.host.shared.loaded = 0;
        try self.following.start(self.files);
        self.whole = 0;
        self.step = .reading;
    }

    /// For `check`, when it does not go on.
    pub fn tellWhatIsMissing(self: *const Start) error{NeverStarts} {
        const renderer = self.renderer;
        std.log.err("the start stopped at {t}: pipelines {}, scans {}, pieces {}, pictures {}, match {}, sound {}, player {}", .{
            self.step,                     renderer.progress.missing == 0, renderer.scans.areShown(), renderer.are_all_begun,
            self.files.arePicturesTaken(), self.isMatchThere(),            self.has_hearing,          self.player.sees(),
        });
        return error.NeverStarts;
    }

    fn server(self: *const Start) !net.Address {
        if (self.match) |match| return match.address();
        return .parse(self.options.address, self.options.port orelse net.default_port);
    }

    fn isMatchThere(self: *const Start) bool {
        return self.match == null or self.has_match;
    }

    pub fn hasSomethingToShow(self: *const Start) bool {
        return self.hasGame() and self.renderer.flats.areMade();
    }

    /// Whether the game runs, so that it can say what is over the picture.
    pub fn hasGame(self: *const Start) bool {
        return self.step != .opening;
    }

    /// From 0 to 1, in parts that take about as long as they count here.
    fn share(self: *const Start) f32 {
        if (self.step == .done) return 1;
        const joined = @as(f32, @floatFromInt(self.whole)) / (settling + 1);
        return 0.02 + self.files.share() * 0.5 + self.renderer.share() * 0.4 + joined * 0.07;
    }

    fn openGame(self: *Start) !void {
        try self.player.open(self.gpa, self.clock, self.options.*);
    }

    fn startHearing(self: *Start) !void {
        try self.hearing.start(self.gpa, self.clock, self.player.host.shared, self.options.*);
    }

    fn startMatch(self: *Start) !void {
        const match = self.match.?;
        try match.start(self.gpa, self.clock, self.options.*);
        const has_own_time = self.clock.played == null;
        if (has_own_time) try match.goOn();
    }

    /// What else has to be worked out from the files before the GPU gets them.
    fn makeReady(self: *Start) !void {
        var cutting = self.clock.io.async(Files.cutWorld, .{self.files});
        const scans = prepareScans(self.gpa, self.clock.io, self.options.*, self.player.host.shared);
        try cutting.await(self.clock.io);
        try scans;
    }
};

/// What the first seconds of the program were like. In nanoseconds, all since it began.
pub const Beginning = struct {
    began: i96,
    first_picture: ?i96 = null,
    world: i96 = 0,
    last: i96 = 0,
    longest_pause: i96 = 0,
    /// When everything was as fine as it gets. Only `check` waits for that.
    finest: ?i96 = null,

    /// A picture with nothing on it does not count as the first one.
    pub fn sawPicture(self: *Beginning, now: i96, is_empty: bool) void {
        const at = now - self.began;
        if (self.first_picture == null and !is_empty) self.first_picture = at;
        self.longest_pause = @max(self.longest_pause, at - self.last);
        self.last = at;
        self.world = at;
    }

    pub fn tell(self: *const Beginning) !void {
        var text: [256]u8 = undefined;
        var out: std.Io.Writer = .fixed(&text);
        try self.write(&out);
        std.debug.print("{s}", .{out.buffered()});
    }

    pub fn write(self: *const Beginning, out: *std.Io.Writer) !void {
        const first = self.first_picture orelse return;
        try out.print("start: something to see after {d:.2} s, the world after {d:.2} s, longest pause between pictures {d:.3} s\n", .{
            seconds(first), seconds(self.world), seconds(self.longest_pause),
        });
        const finest = self.finest orelse return;
        if (finest > self.world) try out.print("start: as good as it gets after {d:.2} s, which takes so long only once\n", .{seconds(finest)});
    }
};
