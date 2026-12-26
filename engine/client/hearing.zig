//! What one player hears. The picture says what sounds, a thread of its own finds the ways to the ear, and whoever has speakers asks for
//! one block after the other on a third thread. A match that plays by itself does all of it between two pictures.
const std = @import("std");
const bridge = @import("bridge");
const math = @import("math");
const net = @import("network");
const physics = @import("physics");
const sound = @import("sound");
const versions = @import("versions");
const Options = @import("options.zig").Options;
const seconds = @import("time.zig").seconds;
const Shared = bridge.Shared;
const V3 = math.V3;
const linux = std.os.linux;

pub const Block = [sound.units.block][2]f32;

pub const Hearing = struct {
    clock: net.Clock,
    shared: *Shared,
    shelf: sound.Shelf,
    mixer: sound.Mixer,
    stage: sound.Stage,
    around: sound.Around,
    room: sound.Room,

    pictures: sound.Ring(sound.Picture, 4) = .{},
    /// Goes up with every picture, for the thread to wait for.
    shown: u32 = 0,
    over: std.atomic.Value(bool) = .init(false),
    thread: ?std.Thread = null,
    edition: u32,
    /// Seconds that it took to make all sounds.
    made_in: f32,

    /// Nanoseconds of work for the ways to the ear, and for the mixing.
    looking: i64 = 0,
    mixing: i64 = 0,

    /// It must stay where it is until `end`. The options say where the recordings of the game are.
    pub fn start(self: *Hearing, gpa: std.mem.Allocator, clock: net.Clock, shared: *Shared, options: Options) !void {
        self.* = .{
            .clock = clock,
            .shared = shared,
            .shelf = .init(.{ .gpa = gpa, .io = clock.io, .folder = options.kept }, versions.sounds, options.sounds),
            .mixer = .{ .room = &self.room },
            .stage = .{ .sounds = &self.shelf.sounds, .mixer = &self.mixer, .around = &self.around },
            .around = undefined,
            .room = undefined,
            .edition = shared.sounds.edition,
            .made_in = 0,
        };
        errdefer self.shelf.deinit();
        self.room.clear();
        self.around.start(.{ .context = shared, .measure = measure, .look = look }, &self.room);

        const before = net.realNow(clock.io);
        try self.shelf.fill(shared.sounds.allRecipes());
        self.made_in = seconds(net.realNow(clock.io) - before);
    }

    /// From now on the ways to the ear are found on a thread of their own.
    pub fn workBeside(self: *Hearing) !void {
        self.thread = try std.Thread.spawn(.{}, run, .{self});
    }

    /// While the walls change that it asks. What sounds already goes on.
    pub fn rest(self: *Hearing) void {
        self.over.store(true, .release);
        if (self.thread) |thread| thread.join();
        self.thread = null;
        self.over.store(false, .release);
    }

    /// Whoever asks for blocks has to stop before.
    pub fn end(self: *Hearing) void {
        self.over.store(true, .release);
        if (self.thread) |thread| thread.join();
        self.shelf.deinit();
    }

    /// After the game has said what is in the next picture. A picture that finds no room is left out, because the next says the same.
    pub fn show(self: *Hearing, eye: bridge.Camera) void {
        const picture = self.pictures.free() orelse return;
        const said = self.shared.sounds.allSaid();
        picture.ear = .{ .at = eye.position, .yaw = eye.yaw, .pitch = eye.pitch };
        picture.at = self.clock.now();
        picture.said_count = @intCast(said.len);
        @memcpy(picture.said[0..said.len], said);
        self.pictures.put();
        if (self.thread == null) return self.lookAround();

        @atomicStore(u32, &self.shown, self.shown +% 1, .release);
        bridge.wake(&self.shown);
    }

    /// For the thread that has the speakers. It never waits.
    pub fn mix(self: *Hearing, out: *Block) void {
        const before = workDone();
        self.mixer.mix(self.clock.now(), out);
        self.mixing += workDone() - before;
    }

    fn run(self: *Hearing) void {
        while (!self.over.load(.acquire)) {
            const shown = @atomicLoad(u32, &self.shown, .acquire);
            self.lookAround();
            bridge.wait(&self.shown, shown, 100);
        }
    }

    fn lookAround(self: *Hearing) void {
        const before = workDone();
        self.makeChanged();
        while (self.pictures.oldest()) |picture| {
            self.stage.show(picture);
            self.pictures.take();
        }
        self.looking += workDone() - before;
    }

    /// A new build of the game may describe its sounds in another way.
    fn makeChanged(self: *Hearing) void {
        const edition = @atomicLoad(u32, &self.shared.sounds.edition, .acquire);
        if (edition == self.edition) return;
        self.edition = edition;
        self.shelf.fill(self.shared.sounds.allRecipes()) catch |reason| std.log.err("cannot make the sounds of the game: {t}", .{reason});
    }

    fn measure(context: *anyopaque, ray: *const sound.Ray) callconv(.c) f32 {
        const shared: *Shared = @ptrCast(@alignCast(context));
        return shared.rayToWhatStays(ray.from, ray.direction, ray.reach);
    }

    fn look(context: *anyopaque, ray: *const sound.Ray, found: *physics.Hit) callconv(.c) bool {
        const shared: *Shared = @ptrCast(@alignCast(context));
        found.* = shared.hitWhatStays(ray.from, ray.direction, ray.reach) orelse return false;
        return true;
    }
};

/// Nanoseconds that this thread has worked.
fn workDone() i64 {
    var time: linux.timespec = undefined;
    _ = linux.clock_gettime(.THREAD_CPUTIME_ID, &time);
    return time.sec * std.time.ns_per_s + time.nsec;
}
