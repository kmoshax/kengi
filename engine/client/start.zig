//! From an empty window to a match that somebody plays. The game can draw over the picture after a moment, and everything that takes long
//! happens beside the pictures: files are read, the driver makes its pipelines, and the world comes to the GPU one thing after the other.
const std = @import("std");
const net = @import("network");
const Beside = @import("crew").Beside;
const Files = @import("files.zig").Files;
const levels = @import("levels");
const Hearing = @import("hearing.zig").Hearing;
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
    /// Where the match is. Nothing until somebody can join it.
    server: ?net.Address = null,
    /// Nobody can read a level before it is known which one. A game may want to ask first.
    knows_match: bool = true,
    /// Whether there is one, or it is on its way.
    has_match: bool = true,
    has_lost: bool = false,
    /// Whether we take part in it, or only look at it.
    plays: bool = true,

    step: Step = .opening,
    is_reading: bool = false,
    has_hearing: bool = false,
    /// Pictures of the whole world so far.
    whole: u32 = 0,

    opening: Beside(Start, void, openGame) = .{},
    reading: Beside(Files, void, Files.read) = .{},
    following: Beside(Files, void, Files.readLevel) = .{},
    tuning: Beside(Start, void, startHearing) = .{},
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

    /// Whatever has begun is finished first. Afterwards the player and the hearing belong to whoever gave them.
    pub fn end(self: *Start) void {
        _ = self.opening.wait() catch {};
        _ = self.reading.wait() catch {};
        _ = self.following.wait() catch {};
        _ = self.preparing.wait() catch {};
        if (self.tuning.wait() catch null) |_| self.has_hearing = true;

        if (self.has_hearing) self.hearing.end();
        self.player.end();
    }

    /// Between two pictures. It takes what is done, and begins what that makes possible.
    pub fn goOn(self: *Start) !void {
        // Reading keeps the whole computer busy, so whatever can be seen first has to be ready before.
        if (!self.is_reading and self.knows_match and self.renderer.flats.areMade()) {
            self.is_reading = true;
            try self.reading.start(self.files);
        }
        if (self.files.takePicture()) |picture| {
            defer picture[1].free(self.gpa);
            try self.renderer.hang(picture[0], picture[1]);
        }
        if (try self.tuning.take()) |_| self.has_hearing = true;

        switch (self.step) {
            .opening => if (try self.opening.take()) |_| {
                try self.tuning.start(self);
                self.step = .reading;
            },
            .reading => if (try self.reading.take() orelse try self.following.take()) |_| {
                try self.player.enter(self.options.*);
                try self.preparing.start(self);
                self.step = .preparing;
            },
            .preparing => if (try self.preparing.take()) |_| {
                try self.renderer.show(worldOf(self.gpa, self.clock.io, self.options.*));
                self.step = .drawing;
            },
            .drawing => if (self.renderer.isComplete() and self.files.arePicturesTaken() and self.server != null and self.has_hearing) {
                self.player.join(self.server.?, if (self.plays) .playing else .watching);
                self.step = .joining;
            },
            .joining => {
                self.whole = if (self.player.sees() and self.renderer.isComplete()) self.whole + 1 else 0;
                if (self.whole > settling) self.step = .done;
            },
            .done => {},
        }
        if (self.step != .opening) self.tell();
    }

    /// The game shows how far it is.
    fn tell(self: *Start) void {
        const shared = self.player.host.shared;
        shared.loaded = self.share();
        shared.matches.state = if (self.has_lost) .lost else if (!self.has_match) .none else if (self.step == .done) .here else .coming;
    }

    /// Whether nothing is at work beside the pictures that another match would disturb.
    pub fn canChange(self: *const Start) bool {
        return self.has_hearing and switch (self.step) {
            .drawing, .joining, .done => true,
            .opening, .reading, .preparing => false,
        };
    }

    /// Goes from here to another match, as soon as `server` is known. Without a level, or in the same one, nothing has to be read again: if the
    /// server is in another one it says so.
    pub fn change(self: *Start, server: ?net.Address, level: ?[]const u8) !void {
        self.server = server;
        self.has_match = true;
        self.has_lost = false;
        const present = self.player.host.shared.level.name();
        const next = level orelse present;
        if (std.mem.eql(u8, next, present)) try self.stay() else try self.follow(next);
    }

    /// The match is gone. What is still read is for the next one.
    pub fn lose(self: *Start) !void {
        self.server = null;
        self.has_match = false;
        self.has_lost = true;
        if (self.step == .joining or self.step == .done) try self.stay();
        self.tell();
    }

    /// The level is still there, and nobody is in it.
    fn stay(self: *Start) !void {
        self.player.leave();
        try self.player.enter(self.options.*);
        self.whole = 0;
        self.step = .drawing;
    }

    /// The match has gone on in another level, so this computer has to follow. Whoever hears has to rest meanwhile.
    pub fn follow(self: *Start, name: []const u8) !void {
        const file = try levels.named(self.gpa, self.clock.io, self.options.folders(), name);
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
            self.files.arePicturesTaken(), self.server != null,            self.has_hearing,          self.player.sees(),
        });
        return error.NeverStarts;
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
