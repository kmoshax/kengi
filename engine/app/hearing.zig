//! What one player hears. The picture says what sounds, a thread of its own finds the ways to the ear, and whoever has speakers asks for
//! one block after the other on a third thread.
const std = @import("std");
const bridge = @import("bridge");
const math = @import("math");
const net = @import("network");
const physics = @import("physics");
const sound = @import("sound");
const seconds = @import("time.zig").seconds;
const Shared = bridge.Shared;
const V3 = math.V3;
const linux = std.os.linux;

pub const Block = [sound.units.block][2]f32;

pub const Hearing = struct {
    io: std.Io,
    shared: *Shared,
    shelf: sound.Shelf,
    mixer: sound.Mixer = .{},
    stage: sound.Stage,

    pictures: sound.Ring(sound.Picture, 4) = .{},
    /// Goes up with every picture, for the thread to wait for.
    shown: u32 = 0,
    over: std.atomic.Value(bool) = .init(false),
    thread: std.Thread,
    edition: u32,
    /// Seconds that it took to make all sounds.
    made_in: f32,

    /// Nanoseconds that did not count, because time stood still.
    rested: std.atomic.Value(i64) = .init(0),
    /// Nanoseconds of work on the two threads.
    looking: i64 = 0,
    mixing: i64 = 0,

    /// It must stay where it is until `end`. `folder` has the recordings of the game, or is empty.
    pub fn start(self: *Hearing, gpa: std.mem.Allocator, io: std.Io, shared: *Shared, folder: []const u8) !void {
        self.* = .{
            .io = io,
            .shared = shared,
            .shelf = .init(gpa, io, folder),
            .stage = .{ .shelf = &self.shelf, .mixer = &self.mixer, .world = .{ .context = shared, .ray = ray } },
            .thread = undefined,
            .edition = shared.sounds.edition,
            .made_in = 0,
        };
        errdefer self.shelf.deinit();

        const before = net.now(io);
        try self.shelf.fill(shared.sounds.allRecipes());
        self.made_in = seconds(net.now(io) - before);
        self.thread = try std.Thread.spawn(.{}, run, .{self});
    }

    /// Whoever asks for blocks has to stop before.
    pub fn end(self: *Hearing) void {
        self.over.store(true, .release);
        self.thread.join();
        self.shelf.deinit();
    }

    /// After the game has said what is in the next picture. A picture that finds no room is left out, because the next says the same.
    pub fn show(self: *Hearing, eye: bridge.Camera) void {
        const picture = self.pictures.free() orelse return;
        const said = self.shared.sounds.allSaid();
        picture.ear = .{ .at = eye.position, .yaw = eye.yaw, .pitch = eye.pitch };
        picture.at = self.now();
        picture.said_count = @intCast(said.len);
        @memcpy(picture.said[0..said.len], said);
        self.pictures.put();

        @atomicStore(u32, &self.shown, self.shown +% 1, .release);
        bridge.wake(&self.shown);
    }

    /// For the thread that has the speakers. It never waits.
    pub fn mix(self: *Hearing, out: *Block) void {
        const before = workDone();
        self.mixer.mix(self.now(), out);
        self.mixing += workDone() - before;
    }

    pub fn rest(self: *Hearing, nanoseconds: i96) void {
        _ = self.rested.fetchAdd(@intCast(nanoseconds), .acq_rel);
    }

    fn now(self: *const Hearing) i96 {
        return net.now(self.io) - self.rested.load(.acquire);
    }

    fn run(self: *Hearing) void {
        while (!self.over.load(.acquire)) {
            const shown = @atomicLoad(u32, &self.shown, .acquire);
            const before = workDone();
            self.makeChanged();
            while (self.pictures.oldest()) |picture| {
                self.stage.show(picture);
                self.pictures.take();
            }
            self.looking += workDone() - before;
            bridge.wait(&self.shown, shown, 100);
        }
    }

    /// A new build of the game may describe its sounds in another way.
    fn makeChanged(self: *Hearing) void {
        const edition = @atomicLoad(u32, &self.shared.sounds.edition, .acquire);
        if (edition == self.edition) return;
        self.edition = edition;
        self.shelf.fill(self.shared.sounds.allRecipes()) catch |reason| std.log.err("cannot make the sounds of the game: {t}", .{reason});
    }

    fn ray(context: *anyopaque, from: V3, direction: V3, reach: f32) f32 {
        const shared: *Shared = @ptrCast(@alignCast(context));
        return physics.ray(shared.wallsThatStay(), from, direction, reach);
    }
};

/// Nanoseconds that this thread has worked.
fn workDone() i64 {
    var time: linux.timespec = undefined;
    _ = linux.clock_gettime(.THREAD_CPUTIME_ID, &time);
    return time.sec * std.time.ns_per_s + time.nsec;
}
