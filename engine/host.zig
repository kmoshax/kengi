//! Starts the game program, gives it commands, and replaces it while the match goes on.
const std = @import("std");
const kit = @import("kit");
const memory = @import("memory.zig");
const pack = @import("pack.zig");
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
    shared: *kit.Shared,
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

    pub fn init(gpa: std.mem.Allocator, io: std.Io, path: []const u8, map: ?pack.Pack, models: u32) !Host {
        const m = try memory.create();
        if (map) |p| try fill(m.shared, p);
        m.shared.model_count = models;
        const id = linux.getpid();
        var h: Host = .{
            .gpa = gpa,
            .io = io,
            .path = path,
            .file = m.file,
            .shared = m.shared,
            .safe = try gpa.alloc(u8, @sizeOf(@FieldType(kit.Shared, "world"))),
            .copies = .{
                try std.fmt.allocPrint(gpa, "{s}.{d}.{d}.a", .{ path, id, m.file }),
                try std.fmt.allocPrint(gpa, "{s}.{d}.{d}.b", .{ path, id, m.file }),
            },
        };
        errdefer h.deinit();
        h.changed = try h.stamp();
        try h.copy();
        if (!try h.launch()) return error.GameDidNotStart;
        return h;
    }
    /// Gives the game what it can bump into.
    fn fill(s: *kit.Shared, p: pack.Pack) !void {
        const solids = p.list(kit.Solid, "solids");
        const faces = p.list(kit.Face, "faces");
        const starts = p.list(kit.Start, "spawns");
        if (solids.len > s.solids.len or faces.len > s.faces.len) return error.MapTooBig;
        const some = @min(starts.len, s.starts.len);
        @memcpy(s.solids[0..solids.len], solids);
        @memcpy(s.faces[0..faces.len], faces);
        @memcpy(s.starts[0..some], starts[0..some]);
        s.solid_count = @intCast(solids.len);
        s.face_count = @intCast(faces.len);
        s.start_count = @intCast(some);
    }
    pub fn deinit(h: *Host) void {
        h.stop();
        for (h.copies) |c| {
            Dir.cwd().deleteFile(h.io, c) catch {};
            h.gpa.free(c);
        }
        h.gpa.free(h.safe);
    }

    fn stamp(h: *Host) !i96 {
        return (try Dir.cwd().statFile(h.io, h.path, .{})).mtime.nanoseconds;
    }
    fn copy(h: *Host) !void {
        const to = h.copies[h.running];
        Dir.cwd().deleteFile(h.io, to) catch {};
        try Dir.cwd().copyFile(h.path, Dir.cwd(), to, h.io, .{});
    }

    fn launch(h: *Host) !bool {
        var number: [16]u8 = undefined;
        const before = @atomicLoad(u32, &h.shared.ready, .acquire);
        h.child = try std.process.spawn(h.io, .{
            .argv = &.{ h.copies[h.running], try std.fmt.bufPrint(&number, "{d}", .{h.file}) },
            .inherit_files = &.{.{ .handle = h.file, .flags = .{ .nonblocking = false } }},
        });
        h.finished = 0;
        return h.waitFor(&h.shared.ready, before, start_ms);
    }
    fn stop(h: *Host) void {
        if (h.child) |*c| c.kill(h.io);
        h.child = null;
    }

    /// False when the program ended or stopped answering. It is gone afterwards.
    fn waitFor(h: *Host, word: *const u32, old: u32, patience: u32) bool {
        var waited: u32 = 0;
        while (@atomicLoad(u32, word, .acquire) == old) {
            memory.wait(word, old, 20);
            if (@atomicLoad(u32, word, .acquire) != old) return true;
            if (h.ended() or waited >= patience) {
                std.log.err("the game {s}", .{if (waited >= patience) "stopped answering" else "crashed"});
                h.stop();
                h.crashes += 1;
                return false;
            }
            waited += 20;
        }
        return true;
    }
    fn ended(h: *Host) bool {
        const c = h.child orelse return true;
        var info: linux.siginfo_t = undefined;
        info.fields.common.first.piduid.pid = 0;
        // Only looks. `stop` collects the ended program.
        _ = linux.waitid(.PID, c.id.?, &info, linux.W.EXITED | linux.W.NOHANG | linux.W.NOWAIT, null);
        return info.fields.common.first.piduid.pid != 0;
    }

    /// Runs one command and waits for it. Does nothing while there is no working game.
    pub fn call(h: *Host, command: kit.Command) void {
        if (h.broken) return;
        const s = h.shared;
        const changes = switch (command) {
            .view, .save, .show => false,
            else => true,
        };
        const state = s.world[s.state_start..][0..s.state_size];
        if (changes) @memcpy(h.safe[0..state.len], state);
        const blocks = s.change_count;
        s.command = command;
        const old = @atomicLoad(u32, &s.answered, .acquire);
        @atomicStore(u32, &s.asked, old +% 1, .release);
        memory.wake(&s.asked);
        if (h.waitFor(&s.answered, old, if (command == .start) start_ms else patience_ms)) {
            h.finished +|= 1;
            return;
        }
        // Undo what the crashed command had done so far. The command itself is skipped.
        if (changes) @memcpy(state, h.safe[0..state.len]);
        while (s.change_count > blocks) {
            s.change_count -= 1;
            const x = s.changes[s.change_count];
            s.cells[x.cell] = x.before;
            s.grid_version += 1;
        }
        h.recover();
    }

    /// After a crash: the same version again if it worked for a while, otherwise the last one that did.
    fn recover(h: *Host) void {
        const worked = h.finished >= proven;
        if (!worked) {
            if (!h.fallback) {
                h.broken = true;
                std.log.err("no working version left. The world is kept until the code changes.", .{});
                return;
            }
            h.running ^= 1;
            h.fallback = false;
            std.log.warn("back to the last version that worked, until the code changes", .{});
        }
        if (!(h.launch() catch false)) h.broken = true;
    }

    /// Switches to newly compiled code, if there is any. The world carries on.
    pub fn refresh(h: *Host) void {
        const time = h.stamp() catch return;
        if (time == h.changed) return;
        h.changed = time;
        if (h.finished >= proven and !h.broken) {
            h.fallback = true;
            h.running ^= 1;
        }
        h.copy() catch {
            // The compiler may still be writing. Look again on the next frame, with the current version running.
            if (h.fallback and h.finished >= proven) h.running ^= 1;
            h.changed = 0;
            return;
        };
        h.stop();
        h.broken = false;
        h.reloads += 1;
        if (!(h.launch() catch false)) return h.recover();
        const real = std.Io.Clock.real.now(h.io).nanoseconds;
        std.debug.print("new game code is running, {d} ms after it was compiled\n", .{@divTrunc(real - time, 1_000_000)});
    }
};
