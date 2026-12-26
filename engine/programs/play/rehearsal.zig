//! Somebody who is not there: presses keys, points at places and takes pictures at moments that the command line names, so that a menu can
//! be looked at without a person at the window.
const std = @import("std");
const input = @import("input");
const png = @import("images").png;
const Renderer = @import("renderer").Renderer;

pub const Rehearsal = struct {
    room: [most]Step = undefined,
    count: usize = 0,
    /// All before it are over.
    next: usize = 0,

    const most = 64;

    /// Such as `8:enter,9:-0.7x0.2,10:/tmp/a.png,11:end`: a key, a place to point at, a picture, and the end.
    pub fn add(self: *Rehearsal, text: []const u8) !void {
        var texts = std.mem.splitScalar(u8, text, ',');
        while (texts.next()) |one| {
            if (self.count == most) return error.TooManySteps;
            const second, const deed = std.mem.cutScalar(u8, one, ':') orelse return error.UnknownOption;
            self.room[self.count] = .{ .second = try std.fmt.parseFloat(f32, second), .deed = try .parse(deed) };
            self.count += 1;
        }
    }

    pub fn isThere(self: *const Rehearsal) bool {
        return self.count > 0;
    }

    /// What is pressed so many seconds after the beginning. Nobody else has a say in it.
    pub fn act(self: *const Rehearsal, time: f32, hands: *input.Input) void {
        hands.keys = .{};
        for (self.room[0..self.count]) |step| {
            if (time < step.second) continue;
            switch (step.deed) {
                .press => |key| if (time < step.second + press_length) hands.keys.add(key),
                .point => |place| hands.pointer = place,
                .picture, .end => {},
            }
        }
    }

    /// Whether this was the last picture.
    pub fn look(self: *Rehearsal, gpa: std.mem.Allocator, io: std.Io, time: f32, renderer: *Renderer) !bool {
        while (self.next < self.count and self.room[self.next].second <= time) {
            defer self.next += 1;
            switch (self.room[self.next].deed) {
                .press, .point => {},
                .end => return true,
                .picture => |path| {
                    const pixels = try renderer.picture(gpa);
                    defer gpa.free(pixels);
                    try png.write(gpa, io, path, pixels, renderer.targets.width, renderer.targets.height);
                },
            }
        }
        return false;
    }
};

/// Long enough that no picture can miss it.
const press_length = 0.1;

const Step = struct { second: f32, deed: Deed };

const Deed = union(enum) {
    press: input.Key,
    /// Right and up from the middle, in halves of the height of the picture.
    point: [2]f32,
    picture: []const u8,
    end,

    fn parse(text: []const u8) !Deed {
        if (std.mem.eql(u8, text, "end")) return .end;
        if (std.mem.endsWith(u8, text, ".png")) return .{ .picture = text };
        if (std.meta.stringToEnum(input.Key, text)) |key| return .{ .press = key };
        const right, const up = std.mem.cutScalar(u8, text, 'x') orelse return error.UnknownKey;
        return .{ .point = .{ try std.fmt.parseFloat(f32, right), try std.fmt.parseFloat(f32, up) } };
    }
};
