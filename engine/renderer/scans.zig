//! The scanned materials that the game named, on the GPU. Whatever changes in their folders shows at once.
const std = @import("std");
const bridge = @import("bridge");
const scans = @import("scans");
const shaders = @import("shaders");
const drawing = @import("drawing");
const V3 = @import("math").V3;
const Head = scans.Head;
const Part = scans.Part;
const Shelf = scans.Shelf;

/// The most that all of them together may take on a GPU with memory of its own, and on one without. With more, those that have the
/// most pixels for each metre get half as many along each side.
const room_when_strong = 640 << 20;
const room_when_weak = 160 << 20;

/// So many pictures from one look at the folder of one scan to the next.
const between_looks = 8;

const Name = [48]u8;

const Loaded = struct {
    name: Name,
    /// As the game says. Sheets of leaves may leave it out.
    wide: f32,
    /// Tells whether its pictures have changed since.
    stamp: ?u64,
    /// Red patches, for as long as its pictures cannot be used.
    head: Head = .{ .width = 1, .height = 1, .levels = 1, .stamp = 0, .average = .{ 0.5, 0, 0 }, .is_sheet = 0, .in_rows = 1 },
    /// Of its pictures on the GPU, which follow each other.
    first: ?u32 = null,
    /// How often its pictures are halved, so that all have room.
    halvings: u32 = 0,

    fn number(self: Loaded, part: Part) u32 {
        const noise = 0;
        return if (self.first) |first| first + @backingInt(part) else noise;
    }

    fn pixelsPerMetre(self: Loaded) f32 {
        const usual_sheet = 0.5;
        const pixels = self.head.withoutLargest(self.halvings).width;
        return @as(f32, @floatFromInt(pixels)) / (if (self.wide > 0) self.wide else usual_sheet);
    }

    fn describe(self: Loaded, scan: bridge.Scan) shaders.Scan {
        const average: V3 = self.head.average;
        const dye = dyeFor(average, scan);
        const wide = scan.wide;
        const high = wide * @as(f32, @floatFromInt(self.head.height)) / @as(f32, @floatFromInt(self.head.width));
        return .{
            .color = self.number(.color),
            .normal = self.number(.normal),
            .rest = self.number(.rest),
            .in_rows = self.head.in_rows,
            .average = average * dye,
            .dye = dye,
            .per_metre = if (wide > 0) .{ 1 / wide, 1 / high } else .{ 1, 1 },
        };
    }
};

/// Makes the average white where the colour of a material should be that of the whole. Very dark pictures stay darker than that,
/// because nothing but their noise would be left.
fn dyeFor(average: V3, scan: bridge.Scan) V3 {
    if (scan.colors != .matched) return @splat(1);
    const darkest = 0.04;
    return @as(V3, @splat(1)) / @max(average, @as(V3, @splat(darkest)));
}

pub const Scans = struct {
    /// Nothing when the game has no scanned materials.
    shelf: ?Shelf,
    /// Those that the world itself names. In what the shaders read they follow all that a game could name.
    of_world: []const bridge.Scan,
    loaded: std.ArrayList(Loaded) = .empty,
    /// Makes one again while the match goes on.
    remaking: ?*Remaking = null,

    pub fn free(self: *Scans, gpa: std.mem.Allocator) void {
        if (self.remaking) |remaking| remaking.end(gpa);
        self.loaded.deinit(gpa);
    }

    /// What the shaders read, in the order in which they were named.
    pub fn prepare(self: *Scans, shot: *const drawing.Shot) !shaders.At(shaders.Scan) {
        const named = shot.shared.namedScans();
        if (named.len + self.of_world.len == 0) return .nowhere;
        const shelf = self.shelf orelse return error.NoFolderOfMaterials;

        const table = shot.room.take(shaders.Scan, bridge.max_scans + self.of_world.len) orelse return error.NoRoom;
        try self.takeIn(shot, shelf, &.{ named, self.of_world });
        for (named, table.items[0..named.len]) |scan, *entry| entry.* = self.entryOf(scan);
        for (self.of_world, table.items[bridge.max_scans..]) |scan, *entry| entry.* = self.entryOf(scan);
        try self.follow(shot, shelf);
        return table.address;
    }

    fn entryOf(self: *const Scans, scan: bridge.Scan) shaders.Scan {
        return self.loaded.items[self.find(&scan.name).?].describe(scan);
    }

    fn find(self: *const Scans, name: *const Name) ?usize {
        for (self.loaded.items, 0..) |known, which| if (std.mem.eql(u8, &known.name, name)) return which;
        return null;
    }

    /// Loads those that were not named before.
    fn takeIn(self: *Scans, shot: *const drawing.Shot, shelf: Shelf, lists: []const []const bridge.Scan) !void {
        const known_before = self.loaded.items.len;
        for (lists) |named| for (named) |*scan| {
            if (self.find(&scan.name) != null) continue;
            const name = scan.text();
            var new: Loaded = .{ .name = scan.name, .wide = scan.wide, .stamp = shelf.stampOf(name) };
            // What is wrong with it is told there, and the match goes on.
            if (shelf.prepare(&.{name})) |_| new.head = shelf.headOf(name) orelse new.head else |_| {}
            try self.loaded.append(shot.gpa, new);
        };
        if (self.loaded.items.len == known_before) return;

        self.fit(known_before, if (shot.gpu.strong) room_when_strong else room_when_weak);
        for (known_before..self.loaded.items.len) |which| try self.show(shot, shelf, which);
    }

    /// Halves the one with the most pixels for each metre, again and again, until there is room for all. Those before `first` are
    /// on the GPU already and stay as they are.
    fn fit(self: *Scans, first: usize, room: usize) void {
        while (self.size() > room) {
            var finest: ?*Loaded = null;
            for (self.loaded.items[first..]) |*known| {
                if (known.halvings + 1 >= known.head.levels) continue;
                if (finest == null or known.pixelsPerMetre() > finest.?.pixelsPerMetre()) finest = known;
            }
            const largest = finest orelse return;
            largest.halvings += 1;
        }
    }

    /// Of all of them on the GPU, in bytes.
    fn size(self: *const Scans) usize {
        var sum: usize = 0;
        for (self.loaded.items) |known| sum += known.head.withoutLargest(known.halvings).size();
        return sum;
    }

    fn show(self: *Scans, shot: *const drawing.Shot, shelf: Shelf, which: usize) !void {
        const known = &self.loaded.items[which];
        const made = shelf.read(textOf(&known.name)) catch return;
        defer made.free(shot.gpa);

        // A picture that is still being drawn needs the list as it was.
        shot.gpu.waitUntilIdle();
        const first = known.first orelse @as(u32, @intCast(shot.bindings.pictures.items.len));
        for (std.enums.values(Part)) |part| {
            const picture = pictureOf(made.withoutLargest(known.halvings), part);
            if (known.first == null) {
                try shot.bindings.addPicture(shot.gpa, shot.gpu, picture);
            } else {
                try shot.bindings.replacePicture(shot.gpu, first + @backingInt(part), picture);
            }
        }
        known.head = made.head;
        known.first = first;
    }

    /// Looks at one after the other, and shows what somebody has changed.
    fn follow(self: *Scans, shot: *const drawing.Shot, shelf: Shelf) !void {
        if (self.remaking) |remaking| {
            if (!remaking.is_done.load(.acquire)) return;
            const which = remaking.which;
            const is_fine = remaking.is_fine;
            remaking.end(shot.gpa);
            self.remaking = null;
            if (is_fine) try self.show(shot, shelf, which);
            return;
        }

        if (shot.count % between_looks != 0) return;
        const which = shot.count / between_looks % self.loaded.items.len;
        const known = &self.loaded.items[which];
        const stamp = shelf.stampOf(textOf(&known.name)) orelse return;
        if (stamp == known.stamp) return;
        // A picture that is only half saved cannot be read. It gets another stamp when the rest comes.
        known.stamp = stamp;
        self.remaking = try .start(shot.gpa, shelf, known.name, which);
    }
};

fn pictureOf(made: scans.Packed.Smaller, part: Part) drawing.Picture {
    return .{
        .width = made.head.width,
        .height = made.head.height,
        .levels = made.head.levels,
        .format = if (part == .color) .packed_colors else .packed_pairs,
        .bytes = made.part(part),
    };
}

/// On a thread of its own, because it takes as long as many pictures.
const Remaking = struct {
    thread: std.Thread,
    shelf: Shelf,
    name: Name,
    which: usize,
    is_done: std.atomic.Value(bool) = .init(false),
    is_fine: bool = false,

    fn start(gpa: std.mem.Allocator, shelf: Shelf, name: Name, which: usize) !*Remaking {
        const self = try gpa.create(Remaking);
        errdefer gpa.destroy(self);
        self.* = .{ .thread = undefined, .shelf = shelf, .name = name, .which = which };
        self.thread = try std.Thread.spawn(.{}, run, .{self});
        return self;
    }

    fn run(self: *Remaking) void {
        self.is_fine = if (self.shelf.prepare(&.{textOf(&self.name)})) true else |_| false;
        self.is_done.store(true, .release);
    }

    fn end(self: *Remaking, gpa: std.mem.Allocator) void {
        self.thread.join();
        gpa.destroy(self);
    }
};

fn textOf(name: *const Name) []const u8 {
    return std.mem.sliceTo(name, 0);
}
