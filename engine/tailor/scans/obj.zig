//! Reads meshes that are given as OBJ files.
const std = @import("std");
const hot = @import("hot");
const vectors = @import("../vectors.zig");
const Allocator = std.mem.Allocator;
const Place = vectors.Place;
const Point = vectors.Point;

pub const Mistake = Allocator.Error || error{ BrokenObj, NotTheSameMesh };

/// One corner of a polygon: the number of its point, and the number of its place on the pictures.
pub const Corner = struct { point: u32, place: u32 };

pub const Polygons = struct {
    corners: []const Corner = &.{},
    /// Where each one ends and the next one begins.
    ends: []const u32 = &.{},

    pub fn of(self: Polygons, number: usize) []const Corner {
        return self.corners[if (number == 0) 0 else self.ends[number - 1]..self.ends[number]];
    }

    pub fn part(self: Polygons, first: usize, last: usize) Range {
        return .{ .all = self, .next = first, .end = last + 1 };
    }

    pub fn each(self: Polygons) Range {
        return .{ .all = self, .next = 0, .end = self.ends.len };
    }

    pub const Range = struct {
        all: Polygons,
        next: usize,
        end: usize,

        pub fn take(self: *Range) ?[]const Corner {
            if (self.next == self.end) return null;
            defer self.next += 1;
            return self.all.of(self.next);
        }
    };

    pub const Making = struct {
        corners: std.ArrayList(Corner) = .empty,
        ends: std.ArrayList(u32) = .empty,

        pub fn add(self: *Making, gpa: Allocator, corners: []const Corner) !void {
            try self.corners.appendSlice(gpa, corners);
            try self.end(gpa);
        }

        /// The corners that were added since the last one ended are one polygon.
        pub fn end(self: *Making, gpa: Allocator) !void {
            try self.ends.append(gpa, @intCast(self.corners.items.len));
        }

        pub fn done(self: *const Making) Polygons {
            return .{ .corners = self.corners.items, .ends = self.ends.items };
        }
    };
};

/// The points of all triangles that a polygon with so many corners is made of, as a fan.
pub fn fan(gpa: Allocator, triangles: *std.ArrayList([3]u32), polygon: []const Corner) !void {
    if (polygon.len < 3) return;
    for (polygon[1 .. polygon.len - 1], polygon[2..]) |second, third| {
        try triangles.append(gpa, .{ polygon[0].point, second.point, third.point });
    }
}

pub const Mesh = struct {
    points: []Point,
    places: []Place,
    groups: []const Group,

    /// What stands before the first name is in a group without one.
    pub const Group = struct { name: []const u8, polygons: Polygons };

    pub fn group(self: *const Mesh, name: []const u8) ?Polygons {
        for (self.groups) |known| if (std.mem.eql(u8, known.name, name)) return known.polygons;
        return null;
    }
};

/// The names of its groups point into `text`.
pub const read = hot.function("tailor.obj.read", readNow);

fn readNow(gpa: Allocator, text: []const u8) Mistake!Mesh {
    var points: std.ArrayList(Point) = .empty;
    var places: std.ArrayList(Place) = .empty;
    var groups: std.StringArrayHashMapUnmanaged(Polygons.Making) = .empty;
    defer groups.deinit(gpa);
    var current: usize = (try groups.getOrPutValue(gpa, "", .{})).index;

    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        var words = std.mem.tokenizeAny(u8, line, " \t\r");
        const kind = std.meta.stringToEnum(enum { v, vt, g, f }, words.next() orelse continue) orelse continue;
        switch (kind) {
            .v => try points.append(gpa, try numbers(3, &words)),
            .vt => try places.append(gpa, try numbers(2, &words)),
            .g => current = (try groups.getOrPutValue(gpa, words.next() orelse "", .{})).index,
            .f => {
                const polygons = &groups.values()[current];
                while (words.next()) |word| try polygons.corners.append(gpa, try cornerOf(word));
                try polygons.end(gpa);
            },
        }
    }

    const known = try gpa.alloc(Mesh.Group, groups.count());
    for (known, groups.keys(), groups.values()) |*one, name, *polygons| one.* = .{ .name = name, .polygons = polygons.done() };
    return .{ .points = points.items, .places = places.items, .groups = known };
}

fn numbers(comptime count: usize, words: anytype) ![count]f32 {
    var found: [count]f32 = undefined;
    for (&found) |*number| number.* = @floatCast(try numberOf(words.next() orelse return error.BrokenObj));
    return found;
}

fn numberOf(word: []const u8) !f64 {
    return std.fmt.parseFloat(f64, word) catch error.BrokenObj;
}

/// They count from 1 in the file.
fn cornerOf(word: []const u8) !Corner {
    var parts = std.mem.splitScalar(u8, word, '/');
    const point = std.fmt.parseInt(u32, parts.first(), 10) catch return error.BrokenObj;
    const place = std.fmt.parseInt(u32, parts.next() orelse "1", 10) catch return error.BrokenObj;
    if (point == 0 or place == 0) return error.BrokenObj;
    return .{ .point = point - 1, .place = place - 1 };
}

/// How far each point of another file is from where it rests, where one metre has `metre` units.
pub const readMoves = hot.function("tailor.obj.readMoves", readMovesNow);

fn readMovesNow(gpa: Allocator, text: []const u8, rest: []const Point, metre: f64) Mistake![]Point {
    const moves = try gpa.alloc(Point, rest.len);
    var next: usize = 0;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        if (!std.mem.startsWith(u8, line, "v ")) continue;
        if (next == rest.len) return error.NotTheSameMesh;
        var words = std.mem.tokenizeAny(u8, line[2..], " \t\r");
        for (&moves[next], rest[next]) |*move, resting| {
            const far: f32 = @floatCast(try numberOf(words.next() orelse return error.BrokenObj) - resting);
            move.* = @floatCast(far / metre);
        }
        next += 1;
    }
    return if (next == rest.len) moves else error.NotTheSameMesh;
}
