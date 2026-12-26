//! A moment of a match in a file: the world as it was shortly before, and what people pressed from then on. It is played again with the
//! code as it is now, so it says within seconds whether a fault is gone. The world comes along even when its entities have other fields.
const std = @import("std");
const bridge = @import("bridge");
const net = @import("network");
const scene = @import("scene");
const Keys = @import("input").Keys;
const Company = @import("people").Company;
const Stance = @import("people").Stance;
const Options = @import("client").Options;
const Plan = @import("server").Plan;
const Server = @import("server").Server;
const Trial = @import("trial.zig").Trial;
const worldIn = @import("server").worldIn;

pub const File = scene.File(struct {
    about: About,
    fields: bridge.Field,
    world: i64,
    memory: u8,
    changes: u64,
    presses: net.Press,
    /// How everybody stood that the first player saw, a little later: what a `Stance` is made of, whose they are, and one after the other.
    members: scene.members.Member,
    owners: Owner,
    stances: u8,
    looks: Look,
});

pub const Owner = extern struct { model: u32, key: u32 };

/// The first player saw the others in one picture as they were in the tick `showing`. `picture` counts those since the server's last tick.
pub const Look = extern struct { tick: u32, picture: u32, showing: f64 };

/// So many ticks after it has begun again, everybody has come and sees the others. Then the bodies go on as they did.
pub const until_all_are_there = 36;

pub const About = extern struct {
    /// What was wrong then, how bad it was, and what is fine.
    what: [96]u8,
    worst: f32,
    limit: f32,
    /// The key of who it was.
    who: u32,
    /// The tick after which the world was like this, and the one in which the fault was seen.
    begins: u32,
    seen: u32,
    seats: [bridge.max_players]net.Seat,
    asked_keys: Keys,
    level: bridge.File,
    /// Of the world in the tick in which the fault was seen.
    sum: u64,
    /// Of the connection, as in the options.
    delay: f32,

    pub fn name(self: *const About) []const u8 {
        return std.mem.sliceTo(&self.what, 0);
    }
};

pub const Moment = struct {
    file: File,
    about: *const About,

    /// It goes on for so many ticks after the fault, and a film begins so many before it.
    const afterwards = 30;
    const before_a_film = 20;

    pub fn read(arena: std.mem.Allocator, io: std.Io, path: []const u8) !Moment {
        const file: File = try .read(arena, io, path);
        const abouts = file.list(.about);
        if (abouts.len != 1) return error.BrokenFile;
        _ = try worldIn(file);
        return .{ .file = file, .about = &abouts[0] };
    }

    /// The match goes on where this one was, over the same kind of connection.
    pub fn prepare(self: Moment, options: *Options, plan: *Plan, trial: *Trial) void {
        const map = self.about.level.whole();
        options.map, plan.map = .{ map, map };
        options.delay, plan.delay = .{ self.about.delay, self.about.delay };
        options.loss, plan.loss = .{ 0, 0 };
        plan.bots = 0;
        const has_camera = trial.eye.count > 0 or trial.beside != null or trial.through != null;
        if (!has_camera and !trial.blind) trial.beside = self.about.who & 0xffff;
    }

    pub fn script(self: Moment) net.Script {
        return .{ .presses = self.file.list(.presses) };
    }

    /// Puts a match that has just begun into this moment.
    pub fn begin(self: Moment, server: *Server) !void {
        server.goOn(self.about.begins, &self.about.seats, self.script());
        server.host.shared.asked_keys = self.about.asked_keys;
        try server.host.goOnWith(try worldIn(self.file));
    }

    /// Lets everybody go on as they stood then.
    pub fn giveBodies(self: Moment, company: *const Company) void {
        const owners = self.file.list(.owners);
        const stances = self.file.list(.stances);
        const size = stances.len / @max(1, owners.len);
        for (owners, 0..) |owner, number| {
            const body = company.bodies.get(.{ .model = owner.model, .key = owner.key }) orelse continue;
            var stance = body.stance();
            scene.members.give(&stance, self.file.list(.members), stances[number * size ..][0..size]);
            body.take(stance);
        }
    }

    /// Nothing when nobody looked then.
    pub fn showingIn(self: Moment, tick: u32, picture: u32) ?f64 {
        for (self.file.list(.looks)) |look| if (look.tick == tick and look.picture == picture) return look.showing;
        return null;
    }

    pub fn isOver(self: Moment, tick: u32, is_filmed: bool) bool {
        return tick >= if (is_filmed) self.about.seen -| before_a_film else self.about.seen + afterwards;
    }
};
