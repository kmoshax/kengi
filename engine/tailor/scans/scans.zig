//! What was scanned from real people: a head that can take many shapes, and a body.
const std = @import("std");
const face_kit = @import("face_kit.zig");
const make_human = @import("make_human.zig");
const obj = @import("obj.zig");
const together = @import("../together.zig");
const vectors = @import("../vectors.zig");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const Point = vectors.Point;
const V3 = vectors.V3;
const all = vectors.all;
const from = vectors.from;
const kept = vectors.kept;

pub const Head = struct {
    /// Where its points rest, in metres.
    points: []const Point,
    places: []const vectors.Place,
    polygons: obj.Polygons,
    /// In the order of their names.
    shapes: []const Shape,
    /// How the points move to become somebody else, the strongest first.
    people: []const []const Point,

    pub const Shape = struct { name: []const u8, moves: []const Point };

    pub fn shape(self: *const Head, name: []const u8) ?[]const Point {
        for (self.shapes) |known| if (std.mem.eql(u8, known.name, name)) return known.moves;
        return null;
    }

    /// The way to a face of its own: so much of each of the people. The eyes stay where they are, so that everybody sees from the same
    /// place.
    pub fn somebody(self: *const Head, gpa: Allocator, mix: []const f64) ![]const Point {
        const moves = try gpa.alloc(Point, self.points.len);
        @memset(moves, @splat(0));
        for (mix, self.people[0..mix.len]) |share, person| {
            for (moves, person) |*move, more| move.* = kept(from(move.*) + from(more) * all(share));
        }

        var sum = all(0);
        var count: f64 = 0;
        for (face_kit.eyes) |eye| for (moves[eye.first .. eye.last + 1]) |move| {
            sum += from(move);
            count += 1;
        };
        for (moves) |*move| move.* = kept(from(move.*) - sum / all(count));
        return moves;
    }
};

pub const Scans = struct { head: Head, body: make_human.Naked };

/// Says which file cannot be read.
pub const Trouble = struct { file: []const u8 = "", why: anyerror = error.Unknown };

pub const Reading = struct {
    arena: Allocator,
    io: Io,
    trouble: *Trouble,

    pub fn read(self: Reading, head: []const u8, body: []const u8) !Scans {
        return .{ .head = try self.readHead(head), .body = try self.readBody(body) };
    }

    fn readBody(self: Reading, folder: []const u8) !make_human.Naked {
        const mesh = try self.contents(folder, make_human.mesh_file);
        const weights = try self.contents(folder, make_human.weights_file);
        return make_human.read(self.arena, mesh, weights) catch |why| self.failed(folder, "", why);
    }

    fn readHead(self: Reading, folder: []const u8) !Head {
        const kit = try std.fs.path.join(self.arena, &.{ folder, face_kit.folder });
        const mesh = obj.read(self.arena, try self.contents(kit, face_kit.resting)) catch |why| return self.failed(kit, face_kit.resting, why);

        const shapes = try self.shapesIn(kit);
        var files: std.ArrayList([]const u8) = .empty;
        for (shapes) |shape| try files.append(self.arena, shape.file);
        for (0..face_kit.most_people) |number| {
            const name = try self.arena.alloc(u8, 16);
            try files.append(self.arena, face_kit.personFile(name, number));
        }
        const moves = try self.readMoves(kit, files.items, mesh.points);

        const known = try self.arena.alloc(Head.Shape, shapes.len);
        for (known, shapes, moves[0..shapes.len]) |*shape, file, move| shape.* = .{ .name = file.name, .moves = move };
        for (mesh.points) |*point| point.* = kept(from(point.*) / all(face_kit.metre));
        for (known, moves[0..shapes.len]) |shape, move| relax(mesh.points, move, face_kit.relaxed(shape.name));
        return .{ .points = mesh.points, .places = mesh.places, .polygons = mesh.group("").?, .shapes = known, .people = moves[shapes.len..] };
    }

    const ShapeFile = struct {
        file: []const u8,
        name: []const u8,

        fn comesFirst(_: void, a: ShapeFile, b: ShapeFile) bool {
            return std.mem.lessThan(u8, a.file, b.file);
        }
    };

    fn shapesIn(self: Reading, folder: []const u8) ![]const ShapeFile {
        var files: std.ArrayList(ShapeFile) = .empty;
        var here = Io.Dir.cwd().openDir(self.io, folder, .{ .iterate = true }) catch |why| return self.failed(folder, "", why);
        defer here.close(self.io);
        var entries = here.iterate();
        while (try entries.next(self.io)) |entry| {
            const name = try face_kit.shapeName(self.arena, entry.name) orelse continue;
            try files.append(self.arena, .{ .file = try self.arena.dupe(u8, entry.name), .name = name });
        }
        std.mem.sortUnstable(ShapeFile, files.items, {}, ShapeFile.comesFirst);
        return files.items;
    }

    /// Several files at the same time.
    fn readMoves(self: Reading, folder: []const u8, files: []const []const u8, rest: []const Point) ![]const []Point {
        const moves = try self.arena.alloc([]Point, files.len);
        const mistakes = try self.arena.alloc(?anyerror, files.len);
        together.each(together.everywhere, files.len, Several{ .reading = self, .folder = folder, .files = files, .rest = rest, .moves = moves, .mistakes = mistakes }, Several.one);
        for (mistakes, files) |mistake, file| if (mistake) |why| return self.failed(folder, file, why);
        return moves;
    }

    const Several = struct {
        reading: Reading,
        folder: []const u8,
        files: []const []const u8,
        rest: []const Point,
        moves: [][]Point,
        mistakes: []?anyerror,

        fn one(self: Several, number: usize) void {
            self.mistakes[number] = null;
            self.moves[number] = self.read(self.files[number]) catch |why| {
                self.mistakes[number] = why;
                return;
            };
        }

        fn read(self: Several, file: []const u8) ![]Point {
            const arena = self.reading.arena;
            const text = try self.reading.contentsOf(self.folder, file);
            return obj.readMoves(arena, text, self.rest, face_kit.metre);
        }
    };

    fn contents(self: Reading, folder: []const u8, file: []const u8) ![]const u8 {
        return self.contentsOf(folder, file) catch |why| self.failed(folder, file, why);
    }

    fn contentsOf(self: Reading, folder: []const u8, file: []const u8) ![]const u8 {
        return Io.Dir.cwd().readFileAlloc(self.io, try std.fs.path.join(self.arena, &.{ folder, file }), self.arena, .unlimited);
    }

    fn failed(self: Reading, folder: []const u8, file: []const u8, why: anyerror) anyerror {
        self.trouble.* = .{ .file = std.fs.path.join(self.arena, &.{ folder, file }) catch folder, .why = why };
        return why;
    }
};

/// From now on the face rests a little way along this move, and only the rest of the way is left.
fn relax(points: []Point, moves: []Point, share: f64) void {
    if (share == 0) return;
    for (points, moves) |*point, *move| {
        point.* = kept(from(point.*) + from(move.*) * all(share));
        move.* = kept(from(move.*) * all(1 - share));
    }
}
