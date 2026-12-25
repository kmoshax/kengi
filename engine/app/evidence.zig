//! Photographs what looks wrong, at that very moment and from close by, with the bones drawn over it.
const std = @import("std");
const math = @import("math");
const physics = @import("physics");
const Camera = @import("bridge").Camera;
const Shared = @import("bridge").Shared;
const Renderer = @import("renderer").Renderer;
const Fault = @import("watch").Fault;
const Watch = @import("watch").Watch;
const png = @import("images").png;
const Pen = @import("pen.zig").Pen;
const V3 = math.V3;
const splat = math.splat;

/// How far away the camera stands, in metres.
const distance = 2.2;
/// A fault is photographed again when it got this much worse.
const much_worse = 1.5;

const Photo = struct { fault: Fault, camera: Camera, pixels: []u8 };

pub const Evidence = struct {
    gpa: std.mem.Allocator,
    /// One for each kind of fault, in the order of the watch.
    photos: std.ArrayList(Photo) = .empty,

    pub fn free(self: *Evidence) void {
        for (self.photos.items) |photo| self.gpa.free(photo.pixels);
        self.photos.deinit(self.gpa);
    }

    /// Whether something in the picture that was just drawn is worth a photograph.
    pub fn isNeeded(self: *Evidence, watch: *Watch) bool {
        for (watch.faults()) |*fault| {
            if (self.isMissing(watch, fault)) return true;
        }
        return false;
    }

    fn isMissing(self: *Evidence, watch: *const Watch, fault: *const Fault) bool {
        const happened_now = fault.times > 0 and fault.second == watch.second;
        const known = self.photoOf(fault) orelse return happened_now;
        return happened_now and fault.worst > known.fault.worst * much_worse;
    }

    pub fn collect(self: *Evidence, watch: *Watch, renderer: *Renderer, shared: *Shared, time: f32) !void {
        for (watch.faults()) |*fault| {
            if (!self.isMissing(watch, fault)) continue;
            const camera = placeCamera(shared, fault.at);
            const photo: Photo = .{ .fault = fault.*, .camera = camera, .pixels = try self.photograph(renderer, shared, camera, time) };
            if (self.photoOf(fault)) |old| {
                self.gpa.free(old.pixels);
                old.* = photo;
            } else try self.photos.append(self.gpa, photo);
        }
    }

    fn photoOf(self: *Evidence, fault: *const Fault) ?*Photo {
        for (self.photos.items) |*photo| {
            if (std.mem.eql(u8, photo.fault.what, fault.what)) return photo;
        }
        return null;
    }

    /// The same moment once more, from another place. Nothing moves, so nobody has to watch.
    fn photograph(self: *Evidence, renderer: *Renderer, shared: *Shared, camera: Camera, time: f32) ![]u8 {
        const watch = renderer.watch;
        renderer.watch = null;
        defer renderer.watch = watch;
        try renderer.draw((try renderer.wait()).?, camera, shared, time);
        return renderer.picture(self.gpa);
    }

    pub fn save(self: *Evidence, io: std.Io, folder: []const u8, width: u32, height: u32) !void {
        for (self.photos.items) |photo| {
            const pen: Pen = .{ .pixels = photo.pixels, .width = width, .height = height, .camera = photo.camera };
            for (photo.fault.lines[0..photo.fault.line_count]) |line| pen.line(line[0], line[1], .{ 255, 220, 60 });
            pen.ring(photo.fault.at, .{ 255, 40, 40 });

            var name: [512]u8 = undefined;
            try png.write(self.gpa, io, try fileOf(&name, folder, photo.fault.what), photo.pixels, width, height);
        }
    }
};

/// "a hand jumps" is in a-hand-jumps.png.
pub fn fileOf(buffer: []u8, folder: []const u8, what: []const u8) ![]const u8 {
    const path = try std.fmt.bufPrint(buffer, "{s}/{s}.png", .{ folder, what });
    std.mem.replaceScalar(u8, path[folder.len..], ' ', '-');
    return path;
}

/// Where nothing stands between the camera and that place.
fn placeCamera(shared: *Shared, at: V3) Camera {
    const side_count = 8;
    const pitch = -0.2;
    var best: Camera = .{};
    var best_free: f32 = -1;
    for (0..side_count) |side| {
        const yaw = @as(f32, @floatFromInt(side)) * 2 * std.math.pi / side_count;
        const back = -math.aim(yaw, pitch);
        const free = physics.ray(shared.walls(), at + back * splat(0.1), back, distance);
        if (free <= best_free) continue;
        best_free = free;
        best = .{ .position = at + back * splat(free * 0.9), .yaw = yaw, .pitch = pitch };
    }
    return best;
}
