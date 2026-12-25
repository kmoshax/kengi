//! From where a check takes its pictures: each `--eye` with each `--pose`.
const std = @import("std");
const Camera = @import("bridge").Camera;
const Options = @import("options.zig").Options;

pub const Look = struct {
    /// Nothing to look through the eyes of the first player.
    eye: ?Camera,
    pose: []const u8,
    /// From 1, or 0 when there is only one place.
    place: usize,
    has_name: bool,

    /// "a.png", or "a-2.png" for the second place and "a-2-run.png" when there are several poses.
    pub fn fileOf(self: Look, buffer: []u8, path: []const u8) ![]const u8 {
        const without_ending = if (std.mem.endsWith(u8, path, ".png")) path[0 .. path.len - 4] else path;
        var writer: std.Io.Writer = .fixed(buffer);
        try writer.writeAll(without_ending);
        if (self.place > 0) try writer.print("-{d}", .{self.place});
        if (self.has_name) try writer.print("-{s}", .{self.pose});
        try writer.writeAll(".png");
        return writer.buffered();
    }
};

pub const Looks = struct {
    options: *const Options,
    place: usize = 0,
    poses: std.mem.SplitIterator(u8, .scalar),

    pub const most = 64;

    pub fn of(options: *const Options) Looks {
        return .{ .options = options, .poses = std.mem.splitScalar(u8, options.pose, ',') };
    }

    pub fn next(self: *Looks) ?Look {
        const eyes = self.options.eyes();
        const pose = self.poses.next() orelse {
            self.place += 1;
            if (self.place >= eyes.len) return null;
            self.poses.reset();
            return self.next();
        };
        return .{
            .eye = if (eyes.len > 0) eyes[self.place] else null,
            .pose = pose,
            .place = if (eyes.len > 1) self.place + 1 else 0,
            .has_name = std.mem.containsAtLeastScalar(u8, self.options.pose, 1, ','),
        };
    }
};
