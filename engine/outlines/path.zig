//! Closed shapes out of curves, as they are drawn with a pen.
const std = @import("std");

/// A place in the plane of the shape.
pub const Point = [2]f32;

/// From `begin` to `end`, pulled toward `via`. In a straight one `via` is the same as `end`.
pub const Curve = struct {
    begin: Point,
    via: Point,
    end: Point,

    pub fn low(self: Curve, axis: u1) f32 {
        return @min(self.begin[axis], self.via[axis], self.end[axis]);
    }

    pub fn high(self: Curve, axis: u1) f32 {
        return @max(self.begin[axis], self.via[axis], self.end[axis]);
    }
};

/// Writes down where the pen goes. More curves than there is room for are left out, and `is_full` says so.
pub const Pen = struct {
    room: []Curve,
    count: usize = 0,
    is_full: bool = false,
    first: Point = .{ 0, 0 },
    at: Point = .{ 0, 0 },

    pub fn curves(self: *const Pen) []Curve {
        return self.room[0..self.count];
    }

    /// Begins another round. The one before is closed.
    pub fn move(self: *Pen, to: Point) void {
        self.close();
        self.first = to;
        self.at = to;
    }

    pub fn line(self: *Pen, to: Point) void {
        self.curve(to, to);
    }

    pub fn curve(self: *Pen, via: Point, to: Point) void {
        const goes_nowhere = std.meta.eql(self.at, to) and std.meta.eql(self.at, via);
        if (goes_nowhere) return;
        if (self.count == self.room.len) {
            self.is_full = true;
            return;
        }
        self.room[self.count] = .{ .begin = self.at, .via = via, .end = to };
        self.count += 1;
        self.at = to;
    }

    pub fn close(self: *Pen) void {
        if (!std.meta.eql(self.at, self.first)) self.line(self.first);
    }
};
