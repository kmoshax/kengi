//! The scanned materials that the game named, on the GPU. Whatever changes in their folders shows at once.
const std = @import("std");
const bridge = @import("bridge");
const scans = @import("scans");
const shaders = @import("shaders");
const vk = @import("vulkan");
const drawing = @import("drawing");
const Shelf = scans.Shelf;

/// The most that all of them together may take on a GPU with memory of its own, and on one without. With more, all of them have
/// half as many pixels along each side.
const room_when_strong = 640 << 20;
const room_when_weak = 160 << 20;

/// So many pictures from one look at the folder of one scan to the next.
const between_looks = 8;

const Loaded = struct {
    name: [48]u8,
    /// Tells whether its pictures have changed since.
    stamp: ?u64,
    head: scans.Head,
    /// The number of its first picture. The others follow it.
    first: u32,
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
        const shelf = if (self.shelf) |*known| known else return error.NoFolderOfMaterials;

        if (self.loaded.items.len == 0) try self.plan(shelf, named, shot.gpu.strong);
        const table = shot.room.take(shaders.Scan, named.len) orelse return error.NoRoom;
        for (named, table.items) |scan, *entry| entry.* = describe(scan, try self.find(shot, shelf, &scan.name));
        try self.follow(shot, shelf);
        return table.address;
    }

    fn describe(scan: bridge.Scan, from: Loaded) shaders.Scan {
        const high = scan.wide * @as(f32, @floatFromInt(from.head.height)) / @as(f32, @floatFromInt(from.head.width));
        return .{
            .color = from.first + @backingInt(scans.Part.color),
            .normal = from.first + @backingInt(scans.Part.normal),
            .rest = from.first + @backingInt(scans.Part.rest),
            .in_rows = from.head.in_rows,
            .average = from.head.average,
            .per_metre = if (scan.wide > 0) .{ 1 / scan.wide, 1 / high } else .{ 1, 1 },
        };
    }

    fn find(self: *Scans, shot: *const drawing.Shot, shelf: *const Shelf, name: *const [48]u8) !Loaded {
        for (self.loaded.items) |known| if (std.mem.eql(u8, &known.name, name)) return known;

        try shelf.prepare(&.{nameOf(name)});
        const stamp = shelf.stampOf(nameOf(name));
        const made = try shelf.read(nameOf(name));
        defer made.free(shot.gpa);

        // A picture that is still being drawn must not lose its list of pictures.
        shot.gpu.waitUntilIdle();
        const first: u32 = @intCast(shot.bindings.pictures.items.len);
        for (std.enums.values(scans.Part)) |part| try shot.bindings.addPicture(shot.gpa, shot.gpu, self.picture(made, part));
        const new: Loaded = .{ .name = name.*, .stamp = stamp, .head = made.head, .first = first };
        try self.loaded.append(shot.gpa, new);
        return new;
    }

    fn picture(self: *const Scans, made: scans.Packed, part: scans.Part) drawing.Picture {
        const smaller = made.withoutLargest(self.halvings);
        return .{
            .width = smaller.head.width,
            .height = smaller.head.height,
            .levels = smaller.head.levels,
            .format = if (part == .color) .packed_colors else .packed_pairs,
            .bytes = smaller.part(part),
        };
    }

    fn plan(self: *Scans, shelf: *const Shelf, named: []const bridge.Scan, is_strong: bool) !void {
        var all: usize = 0;
        for (named) |scan| all += (shelf.headOf(nameOf(&scan.name)) orelse continue).size();
        const room: usize = if (is_strong) room_when_strong else room_when_weak;
        while (all > room) : (all /= 4) self.halvings += 1;
    }

    /// Looks at one after the other, and shows what somebody has changed.
    fn follow(self: *Scans, shot: *const drawing.Shot, shelf: *const Shelf) !void {
        if (self.remaking) |remaking| {
            if (!remaking.is_done.load(.acquire)) return;
            defer {
                remaking.end(shot.gpa);
                self.remaking = null;
            }
            // Whoever saves a picture may not be finished yet. Its next change is seen as well.
            if (remaking.is_fine) try self.replace(shot, shelf, remaking.which);
            return;
        }

        if (shot.count % between_looks != 0) return;
        const which = shot.count / between_looks % self.loaded.items.len;
        const known = &self.loaded.items[which];
        const stamp = shelf.stampOf(nameOf(&known.name));
        if (stamp == null or stamp.? == known.stamp) return;
        known.stamp = stamp;
        self.remaking = try .start(shot.gpa, shelf, nameOf(&known.name), which);
    }

    fn replace(self: *Scans, shot: *const drawing.Shot, shelf: *const Shelf, which: usize) !void {
        const known = &self.loaded.items[which];
        const made = shelf.read(nameOf(&known.name)) catch return;
        defer made.free(shot.gpa);
        known.head = made.head;
        for (std.enums.values(scans.Part)) |part| {
            try shot.bindings.replacePicture(shot.gpu, known.first + @backingInt(part), self.picture(made, part));
        }
    }
};

/// On a thread of its own, because it takes as long as many pictures.
const Remaking = struct {
    thread: std.Thread,
    shelf: *const Shelf,
    name: []const u8,
    which: usize,
    is_done: std.atomic.Value(bool) = .init(false),
    is_fine: bool = false,

    fn start(gpa: std.mem.Allocator, shelf: *const Shelf, name: []const u8, which: usize) !*Remaking {
        const self = try gpa.create(Remaking);
        errdefer gpa.destroy(self);
        self.* = .{ .thread = undefined, .shelf = shelf, .name = name, .which = which };
        self.thread = try std.Thread.spawn(.{}, run, .{self});
        return self;
    }

    fn run(self: *Remaking) void {
        self.is_fine = if (self.shelf.prepare(&.{self.name})) true else |_| false;
        self.is_done.store(true, .release);
    }

    fn end(self: *Remaking, gpa: std.mem.Allocator) void {
        self.thread.join();
        gpa.destroy(self);
    }
};

pub fn nameOf(name: *const [48]u8) []const u8 {
    return std.mem.sliceTo(name, 0);
}
