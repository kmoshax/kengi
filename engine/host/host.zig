//! Starts the game program, gives it commands, and replaces it while the match goes on.
const std = @import("std");
const bridge = @import("bridge");
const pack = @import("scene");
const Kept = @import("kept.zig").Kept;
const Shared = bridge.Shared;
const linux = std.os.linux;
const Dir = std.Io.Dir;

/// How many milliseconds the game may take for an answer. Making a large world takes a while, most of all while a compiler is running too.
pub const Patience = struct {
    tick: u32,
    start: u32,

    /// Longer than any sane tick, shorter than what a player can bear.
    pub const of_players: Patience = .{ .tick = 2000, .start = 20_000 };
    /// Nobody waits, and a busy computer must not look like a game that hangs.
    pub const of_checks: Patience = .{ .tick = 60_000, .start = 180_000 };
};

pub const Host = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    /// Where the compiler puts each new version in place of the one before.
    path: []const u8,
    /// The one running, and the last one that proved itself. As long as it is open, a version that was replaced can still be started.
    versions: [2]?std.Io.File = @splat(null),
    running: u1 = 0,
    /// Commands the running version has finished. After `proven` of them we would go back to it.
    finished: u32 = 0,
    fallback: bool = false,

    file: std.posix.fd_t,
    shared: *Shared,
    child: ?std.process.Child = null,
    changed: i96 = 0,
    /// Nothing left to run. The world is kept until there is new code.
    broken: bool = false,
    crashes: u32 = 0,
    reloads: u32 = 0,

    patience: Patience,

    const proven = 120;

    pub fn init(gpa: std.mem.Allocator, io: std.Io, path: []const u8, patience: Patience) !Host {
        const memory_file = try bridge.create();
        const shared = memory_file.shared;

        var self: Host = .{
            .gpa = gpa,
            .io = io,
            .path = path,
            .patience = patience,
            .file = memory_file.file,
            .shared = shared,
        };
        errdefer self.deinit();

        self.changed = try self.stamp();
        try self.open();
        var kept: Kept = try .read(gpa, io, path, shared);
        defer kept.free(gpa);
        if (!try self.launch()) return error.GameDidNotStart;
        kept.save(gpa, io, shared) catch |err| std.log.warn("what the game worked out could not be kept: {t}", .{err});
        return self;
    }

    /// Gives the game what it can bump into, and what it may ask for. No command may be running.
    pub fn giveMap(self: *Host, map: pack.Map) !void {
        const shared = self.shared;
        const solids = map.list(.solids);
        const planes = map.list(.faces);
        const places = map.list(.places);
        if (solids.len > shared.solids.len or planes.len > shared.planes.len) return error.MapTooBig;
        const place_count = @min(places.len, shared.places.len);

        @memcpy(shared.solids[0..solids.len], solids);
        @memcpy(shared.planes[0..planes.len], planes);
        @memcpy(shared.places[0..place_count], places[0..place_count]);
        shared.solid_count = @intCast(solids.len);
        shared.solid_group_count = @intCast(pack.solids.arrange(shared.solids[0..solids.len], &shared.solid_groups));
        shared.plane_count = @intCast(planes.len);
        shared.place_count = @intCast(place_count);
        shared.water_count = try copyAll(&shared.waters, map.list(.waters));
        shared.loose_count = try copyAll(&shared.loose, map.list(.loose));
        shared.region_count = try copyAll(&shared.regions, map.list(.regions));
        try givePlants(shared, map);
    }

    fn copyAll(room: anytype, all: []const @TypeOf(room[0])) !u32 {
        if (all.len > room.len) return error.MapTooBig;
        @memcpy(room[0..all.len], all);
        return @intCast(all.len);
    }

    /// What has no shape in the file is for the game to grow.
    fn givePlants(shared: *Shared, map: pack.Map) !void {
        const kinds = map.list(.kinds);
        shared.plant_count = 0;
        for (map.list(.copies)) |one| {
            const kind = kinds[one.kind];
            if (kind.count > 0) continue;
            if (shared.plant_count == shared.plants.len) return error.MapTooBig;

            shared.plants[shared.plant_count] = .{
                .position = one.position,
                .yaw = std.math.atan2(-one.right[2], one.right[0]),
                .size = @sqrt(one.right[0] * one.right[0] + one.right[2] * one.right[2]),
                .kind = kind.name,
            };
            shared.plant_count += 1;
        }
    }

    pub fn deinit(self: *Host) void {
        self.stop();
        for (self.versions) |known| if (known) |file| file.close(self.io);
    }

    fn stamp(self: *Host) !i96 {
        return (try Dir.cwd().statFile(self.io, self.path, .{})).mtime.nanoseconds;
    }

    fn open(self: *Host) !void {
        const file = try Dir.cwd().openFile(self.io, self.path, .{});
        const place = &self.versions[self.running];
        if (place.*) |old| old.close(self.io);
        place.* = file;
    }

    fn launch(self: *Host) !bool {
        var number: [16]u8 = undefined;
        const before = @atomicLoad(u32, &self.shared.ready, .acquire);
        self.child = try std.process.spawn(self.io, .{
            .exe = .{ .file = self.versions[self.running].? },
            .argv = &.{ self.path, try std.fmt.bufPrint(&number, "{d}", .{self.file}) },
            .inherit_files = &.{.{ .handle = self.file, .flags = .{ .nonblocking = false } }},
        });
        self.finished = 0;
        return self.waitFor(&self.shared.ready, before, self.patience.start);
    }

    fn stop(self: *Host) void {
        if (self.child) |*child| child.kill(self.io);
        self.child = null;
    }

    /// False when the program ended or stopped answering. It is gone afterwards.
    fn waitFor(self: *Host, word: *const u32, old: u32, patience: u32) bool {
        const pause = 20;
        var waited: u32 = 0;
        while (true) : (waited += pause) {
            bridge.wait(word, old, pause);
            if (@atomicLoad(u32, word, .acquire) != old) return true;

            const too_late = waited >= patience;
            if (!too_late and !self.ended()) continue;
            std.log.err("the game {s}", .{if (too_late) "stopped answering" else "crashed"});
            self.stop();
            self.crashes += 1;
            return false;
        }
    }

    /// Only looks. `stop` collects the ended program.
    fn ended(self: *Host) bool {
        const child = self.child orelse return true;
        var info: linux.siginfo_t = undefined;
        const who = &info.fields.common.first.piduid;
        who.pid = 0;
        _ = linux.waitid(.PID, child.id.?, &info, linux.W.EXITED | linux.W.NOHANG | linux.W.NOWAIT, null);
        return who.pid != 0;
    }

    /// Runs one command and waits for it. Does nothing while there is no working game.
    pub fn call(self: *Host, command: bridge.Command) void {
        if (self.broken) return;
        const changes_before = self.shared.ledger.change_count;
        if (self.ask(command)) {
            self.finished +|= 1;
            return;
        }
        // The command is skipped. Its world was not written down yet, and what it did to the ledger is undone.
        self.shared.ledger.undo(changes_before);
        self.recover();
    }

    fn ask(self: *Host, command: bridge.Command) bool {
        const shared = self.shared;
        shared.command = command;
        const old = @atomicLoad(u32, &shared.answered, .acquire);
        @atomicStore(u32, &shared.asked, old +% 1, .release);
        bridge.wake(&shared.asked);
        return self.waitFor(&shared.answered, old, if (command == .start) self.patience.start else self.patience.tick);
    }

    /// After a crash: the same version again if it worked for a while, otherwise the last one that did.
    fn recover(self: *Host) void {
        const worked = self.finished >= proven;
        if (!worked) {
            if (!self.fallback) {
                self.broken = true;
                std.log.err("no working version left. The world is kept until the code changes.", .{});
                return;
            }
            self.running ^= 1;
            self.fallback = false;
            std.log.warn("back to the last version that worked, until the code changes", .{});
        }
        if (!(self.launch() catch false)) self.broken = true;
    }

    /// Switches to newly compiled code, if there is any. The world carries on.
    pub fn refresh(self: *Host) void {
        const time = self.stamp() catch return;
        if (time == self.changed) return;
        self.changed = time;
        if (self.finished >= proven and !self.broken) {
            self.fallback = true;
            self.running ^= 1;
        }
        self.open() catch {
            // Look again on the next frame, with the current version running.
            if (self.fallback and self.finished >= proven) self.running ^= 1;
            self.changed = 0;
            return;
        };
        self.stop();
        self.broken = false;
        self.reloads += 1;
        if (!(self.launch() catch false)) return self.recover();
        const real = std.Io.Clock.real.now(self.io).nanoseconds;
        std.debug.print("new game code is running, {d} ms after it was compiled\n", .{@divTrunc(real - time, 1_000_000)});
    }
};
