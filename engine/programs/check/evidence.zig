//! Photographs what looks wrong, at that very moment and from close by, with the bones drawn over it.
const std = @import("std");
const math = @import("math");
const physics = @import("physics");
const Camera = @import("bridge").Camera;
const Shared = @import("bridge").Shared;
const Renderer = @import("renderer").Renderer;
const Fault = @import("watch").Fault;
const Seen = @import("watch").Seen;
const Watch = @import("watch").Watch;
const png = @import("images").png;
const Pen = @import("pen.zig").Pen;
const cameraFor = @import("companion.zig").cameraFor;
const V3 = math.V3;

/// How far away the camera stands, in metres.
const distance = 2.2;
/// A fault is photographed again when it got this much worse.
const much_worse = 1.5;

/// Nothing is drawn over a photograph without a camera: it is what the player saw.
const Photo = struct { fault: Fault, camera: ?Camera, pixels: []u8 };

pub const Evidence = struct {
    gpa: std.mem.Allocator,
    /// One for each kind of fault, in the order of the watch.
    photos: std.ArrayList(Photo) = .empty,

    pub fn free(self: *Evidence) void {
        for (self.photos.items) |photo| self.gpa.free(photo.pixels);
        self.photos.deinit(self.gpa);
    }

    /// Whether something that was just seen in this way is worth a photograph.
    pub fn isNeeded(self: *Evidence, watch: *Watch, seen: Seen) bool {
        for (watch.faults()) |*fault| {
            if (self.isMissing(watch, fault, seen)) return true;
        }
        return false;
    }

    fn isMissing(self: *Evidence, watch: *const Watch, fault: *const Fault, seen: Seen) bool {
        if (fault.seen != seen) return false;
        const happened_now = fault.times > 0 and fault.second == watch.second;
        const known = self.photoOf(fault) orelse return happened_now;
        return happened_now and fault.worst > known.fault.worst * much_worse;
    }

    /// Draws the same moment again, so what was on the screen is gone.
    pub fn lookClosely(self: *Evidence, watch: *Watch, renderer: *Renderer, shared: *Shared, time: f32) !void {
        for (watch.faults()) |*fault| {
            if (!self.isMissing(watch, fault, .from_close_by)) continue;
            // Nobody else sees the arms before the eye of the player.
            const camera = if (shared.pieces.people.isBeforeEye(fault.who)) null else cameraFor(shared, fault.at, distance);
            try self.keep(.{ .fault = fault.*, .camera = camera, .pixels = try self.photograph(renderer, shared, camera, time) });
        }
    }

    /// Keeps what is still on the screen. It is one picture younger than the one that was wrong.
    pub fn keepScreen(self: *Evidence, watch: *Watch, renderer: *Renderer) !void {
        for (watch.faults()) |*fault| {
            if (!self.isMissing(watch, fault, .in_the_picture)) continue;
            try self.keep(.{ .fault = fault.*, .camera = null, .pixels = try renderer.picture(self.gpa) });
        }
    }

    fn keep(self: *Evidence, photo: Photo) !void {
        const old = self.photoOf(&photo.fault) orelse return self.photos.append(self.gpa, photo);
        self.gpa.free(old.pixels);
        old.* = photo;
    }

    fn photoOf(self: *Evidence, fault: *const Fault) ?*Photo {
        for (self.photos.items) |*photo| {
            if (std.mem.eql(u8, photo.fault.what, fault.what)) return photo;
        }
        return null;
    }

    /// The same moment once more, from another place. Nothing moves, so nobody has to watch.
    fn photograph(self: *Evidence, renderer: *Renderer, shared: *Shared, camera: ?Camera, time: f32) ![]u8 {
        const watch = renderer.watch;
        renderer.watch = null;
        defer renderer.watch = watch;
        if (camera != null) shared.leaveEye();
        try renderer.draw((try renderer.wait()).?, camera orelse shared.camera, shared, time);
        return renderer.picture(self.gpa);
    }

    pub fn save(self: *Evidence, io: std.Io, folder: []const u8, width: u32, height: u32) !void {
        for (self.photos.items) |photo| {
            if (photo.camera) |camera| {
                const pen: Pen = .{ .pixels = photo.pixels, .width = width, .height = height, .camera = camera };
                for (photo.fault.lines[0..photo.fault.line_count]) |line| pen.line(line[0], line[1], .{ 255, 220, 60 });
                pen.ring(photo.fault.at, .{ 255, 40, 40 });
            }

            var name: [512]u8 = undefined;
            try png.write(self.gpa, io, try fileOf(&name, folder, photo.fault.what, "png"), photo.pixels, width, height);
        }
    }
};

/// "a hand jumps" is in a-hand-jumps.png.
pub fn fileOf(buffer: []u8, folder: []const u8, what: []const u8, ending: []const u8) ![]const u8 {
    const path = try std.fmt.bufPrint(buffer, "{s}/{s}.{s}", .{ folder, what, ending });
    std.mem.replaceScalar(u8, path[folder.len..], ' ', '-');
    return path;
}
