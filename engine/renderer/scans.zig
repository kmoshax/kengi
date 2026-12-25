//! The scanned materials that the game named, on the GPU. Whatever changes in their folders shows at once.
const std = @import("std");
const bridge = @import("bridge");
const scans = @import("scans");
const shaders = @import("shaders");
const drawing = @import("drawing");
const Head = scans.Head;
const Part = scans.Part;
const Shelf = scans.Shelf;

/// The most that all of them together may take on a GPU with memory of its own, and on one without. With more, all of them have
/// half as many pixels along each side.
const room_when_strong = 640 << 20;
const room_when_weak = 160 << 20;

/// So many pictures from one look at the folder of one scan to the next.
const between_looks = 8;

const Name = [48]u8;

const Loaded = struct {
    name: Name,
    /// Tells whether its pictures have changed since.
    stamp: ?u64,
    /// Red patches, for as long as its pictures cannot be used.
    head: Head = .{ .width = 1, .height = 1, .levels = 1, .stamp = 0, .average = .{ 0.5, 0, 0 }, .is_sheet = 0, .in_rows = 1 },
    /// Of its pictures on the GPU, which follow each other.
    first: ?u32 = null,

    fn number(self: Loaded, part: Part) u32 {
        const noise = 0;
        return if (self.first) |first| first + @backingInt(part) else noise;
    }

    fn describe(self: Loaded, wide: f32) shaders.Scan {
        const high = wide * @as(f32, @floatFromInt(self.head.height)) / @as(f32, @floatFromInt(self.head.width));
        return .{
            .color = self.number(.color),
            .normal = self.number(.normal),
            .rest = self.number(.rest),
            .in_rows = self.head.in_rows,
            .average = self.head.average,
            .per_metre = if (wide > 0) .{ 1 / wide, 1 / high } else .{ 1, 1 },
        };
    }
};

pub const Scans = struct {
    /// Nothing when the game has no scanned materials.
    shelf: ?Shelf,
    loaded: std.ArrayList(Loaded) = .empty,
    /// How often their pictures are halved to fit in.
    halvings: u32 = 0,
    /// Makes one again while the match goes on.
    remaking: ?*Remaking = null,

    pub fn free(self: *Scans, gpa: std.mem.Allocator) void {
        if (self.remaking) |remaking| remaking.end(gpa);
        self.loaded.deinit(gpa);
    }

    /// What the shaders read, in the order in which the game has named them.
    pub fn prepare(self: *Scans, shot: *const drawing.Shot) !shaders.At(shaders.Scan) {
        const named = shot.shared.namedScans();
        if (named.len == 0) return .nowhere;
        const shelf = self.shelf orelse return error.NoFolderOfMaterials;

        if (self.loaded.items.len == 0) self.plan(shelf, named, shot.gpu.strong);
        const table = shot.room.take(shaders.Scan, named.len) orelse return error.NoRoom;
        for (named, table.items) |scan, *entry| {
            const which = self.find(&scan.name) orelse try self.add(shot, shelf, &scan.name);
            entry.* = self.loaded.items[which].describe(scan.wide);
        }
        try self.follow(shot, shelf);
        return table.address;
    }

    fn plan(self: *Scans, shelf: Shelf, named: []const bridge.Scan, is_strong: bool) void {
        var all: usize = 0;
        for (named) |scan| all += (shelf.headOf(textOf(&scan.name)) orelse continue).size();
        const room: usize = if (is_strong) room_when_strong else room_when_weak;
        while (all > room) : (all /= 4) self.halvings += 1;
    }

    fn find(self: *const Scans, name: *const Name) ?usize {
        for (self.loaded.items, 0..) |known, which| if (std.mem.eql(u8, &known.name, name)) return which;
        return null;
    }

    fn add(self: *Scans, shot: *const drawing.Shot, shelf: Shelf, name: *const Name) !usize {
        const which = self.loaded.items.len;
        try self.loaded.append(shot.gpa, .{ .name = name.*, .stamp = shelf.stampOf(textOf(name)) });
        // What is wrong with it was told already, and the match goes on.
        shelf.prepare(&.{textOf(name)}) catch return which;
        try self.show(shot, shelf, which);
        return which;
    }

    fn show(self: *Scans, shot: *const drawing.Shot, shelf: Shelf, which: usize) !void {
        const known = &self.loaded.items[which];
        const made = shelf.read(textOf(&known.name)) catch return;
        defer made.free(shot.gpa);

        // A picture that is still being drawn needs the list as it was.
        shot.gpu.waitUntilIdle();
        const first = known.first orelse @as(u32, @intCast(shot.bindings.pictures.items.len));
        for (std.enums.values(Part)) |part| {
            const picture = pictureOf(made.withoutLargest(self.halvings), part);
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
