//! Starts the game program, gives it commands, and replaces it while the match goes on.
const std = @import("std");
const bridge = @import("bridge");
const pack = @import("scene");
const Shared = bridge.Shared;
const linux = std.os.linux;
const Dir = std.Io.Dir;

pub const Host = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    /// What the compiler writes. We run a copy, so that it can write the next one at any time.
    path: []const u8,
    /// Two copies: the one running, and the last one that proved itself.
    copies: [2][]const u8,
    running: u1 = 0,
    /// Commands the running version has finished. After `proven` of them we would go back to it.
    finished: u32 = 0,
    fallback: bool = false,

    file: std.posix.fd_t,
    shared: *Shared,
    child: ?std.process.Child = null,
    changed: i96 = 0,
    /// The world before the current command, for when it crashes halfway.
    safe: []u8,
    /// Nothing left to run. The world is kept until there is new code.
    broken: bool = false,
    crashes: u32 = 0,
    reloads: u32 = 0,

    /// Longer than any sane tick, shorter than a player's patience.
    const patience_ms = 2000;
    /// Making a large world takes a while, most of all while a compiler is running too.
    const start_ms = 20_000;
    const proven = 120;

    pub fn init(gpa: std.mem.Allocator, io: std.Io, path: []const u8, map: ?pack.Map, model_count: u32) !Host {
        const memory_file = try bridge.create();
        const shared = memory_file.shared;
        shared.model_count = model_count;
        if (map) |known| try giveMap(shared, known);

        // Several matches may run the same game at once.
        const unique = .{ path, linux.getpid(), memory_file.file };
        var self: Host = .{
            .gpa = gpa,
            .io = io,
            .path = path,
            .file = memory_file.file,
            .shared = shared,
            .safe = try gpa.alloc(u8, shared.world.len),
            .copies = .{
                try std.fmt.allocPrint(gpa, "{s}.{d}.{d}.a", unique),
                try std.fmt.allocPrint(gpa, "{s}.{d}.{d}.b", unique),
            },
        };
        errdefer self.deinit();

        self.changed = try self.stamp();
        try self.copy();
        if (!try self.launch()) return error.GameDidNotStart;
        return self;
    }

    /// Gives the game what it can bump into.
    fn giveMap(shared: *Shared, map: pack.Map) !void {
        const solids = map.list(.solids);
        const planes = map.list(.faces);
        const places = map.list(.places);
        if (solids.len > shared.solids.len or planes.len > shared.planes.len) return error.MapTooBig;
        const place_count = @min(places.len, shared.places.len);

        @memcpy(shared.solids[0..solids.len], solids);
        @memcpy(shared.planes[0..planes.len], planes);
        @memcpy(shared.places[0..place_count], places[0..place_count]);
        shared.solid_count = @intCast(solids.len);
        shared.plane_count = @intCast(planes.len);
        shared.place_count = @intCast(place_count);
    }

    pub fn deinit(self: *Host) void {
        self.stop();
        for (self.copies) |path| {
            Dir.cwd().deleteFile(self.io, path) catch {};
            self.gpa.free(path);
        }
        self.gpa.free(self.safe);
    }

    fn stamp(self: *Host) !i96 {
        return (try Dir.cwd().statFile(self.io, self.path, .{})).mtime.nanoseconds;
    }

    fn copy(self: *Host) !void {
        const to = self.copies[self.running];
        Dir.cwd().deleteFile(self.io, to) catch {};
        try Dir.cwd().copyFile(self.path, Dir.cwd(), to, self.io, .{});
    }

    fn launch(self: *Host) !bool {
        var number: [16]u8 = undefined;
        const before = @atomicLoad(u32, &self.shared.ready, .acquire);
        self.child = try std.process.spawn(self.io, .{
            .argv = &.{ self.copies[self.running], try std.fmt.bufPrint(&number, "{d}", .{self.file}) },
            .inherit_files = &.{.{ .handle = self.file, .flags = .{ .nonblocking = false } }},
        });
        self.finished = 0;
        return self.waitFor(&self.shared.ready, before, start_ms);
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
        const shared = self.shared;
        const changes_the_world = switch (command) {
            .view, .save, .show => false,
            .start, .tick, .predict, .load, .join, .leave => true,
        };
        const state = shared.world[shared.state_start..][0..shared.state_size];
        const state_before = self.safe[0..state.len];
        const changes_before = shared.change_count;
        if (changes_the_world) @memcpy(state_before, state);

        if (self.ask(command)) {
            self.finished +|= 1;
            return;
        }
        // The command is skipped, and what it had done so far is undone.
        if (changes_the_world) @memcpy(state, state_before);
        self.undoBlocks(changes_before);
        self.recover();
    }

    fn ask(self: *Host, command: bridge.Command) bool {
        const shared = self.shared;
        shared.command = command;
        const old = @atomicLoad(u32, &shared.answered, .acquire);
        @atomicStore(u32, &shared.asked, old +% 1, .release);
        bridge.wake(&shared.asked);
        return self.waitFor(&shared.answered, old, if (command == .start) start_ms else patience_ms);
    }

    fn undoBlocks(self: *Host, change_count: u32) void {
        const shared = self.shared;
        while (shared.change_count > change_count) {
            shared.change_count -= 1;
            const change = shared.changes[shared.change_count];
            shared.cells[change.cell] = change.before;
            shared.grid_version += 1;
        }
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
        self.copy() catch {
            // The compiler may still be writing. Look again on the next frame, with the current version running.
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
