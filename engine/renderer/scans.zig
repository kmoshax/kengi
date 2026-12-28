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
const Name = scans.Name;
const Packed = scans.Packed;

/// The most that all of them together may take on a GPU with memory of its own, and on one without. With more, those that have the
/// most pixels for each metre get half as many along each side.
const room_when_strong = 640 << 20;
const room_when_weak = 160 << 20;
/// Once so many bytes are on their way to the GPU, the rest waits for the next picture.
const enough_for_one_picture = 16 << 20;
/// So many files of a new world are read at the same time.
const most_coming = 16;

const Loaded = struct {
    name: Name,
    /// As the game says. Sheets of leaves may leave it out.
    wide: f32,
    /// Tells whether its pictures have changed since.
    stamp: ?u64,
    /// Red patches, for as long as its pictures cannot be used.
    head: Head = .{ .width = 1, .height = 1, .levels = 1, .stamp = 0, .average = .{ 0.5, 0, 0 }, .fourth = .height, .order = .rows, .wide = 1, .part_count = 3 },
    /// Of its pictures on the GPU, which follow each other, and how many there are.
    first: ?u32 = null,
    count: u32 = 0,
    /// What was read with an error has arrived too, and stays red.
    state: enum { waiting, coming, arrived } = .waiting,
    /// How often its pictures are halved, so that all have room.
    halvings: u32 = 0,
    /// It still lacks levels for which there is room.
    is_rough: bool = false,

    fn number(self: Loaded, part: Part) u32 {
        const noise = 0;
        if (@backingInt(part) >= self.head.part_count) return shaders.no_picture;
        return if (self.first) |first| first + @backingInt(part) else noise;
    }

    fn onGpu(self: Loaded) Head {
        return self.head.withoutLargest(self.halvings);
    }

    fn pixelsPerMetre(self: Loaded) f32 {
        const usual_sheet = 0.5;
        return @as(f32, @floatFromInt(self.onGpu().width)) / (if (self.wide > 0) self.wide else usual_sheet);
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
            .order = switch (self.head.order) {
                .none => .no_order,
                .grain => .grain,
                .rows => .rows,
            },
            .average = average * dye,
            .dye = dye,
            .per_metre = if (wide > 0) .{ 1 / wide, 1 / high } else .{ 1, 1 },
            .fourth = switch (self.head.fourth) {
                .height => .heights,
                .cover => .covers,
                .metal => .metals,
                .leaf => .covers_leaves,
            },
            .shining = self.head.shining,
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

/// Pictures on the GPU that follow each other.
const Places = struct { first: u32, count: u32 };

pub const Scans = struct {
    /// Nothing when the game has no scanned materials.
    shelf: ?Shelf,
    /// Those that the world itself names. In what the shaders read they follow all that a game could name.
    of_world: []const bridge.Scan,
    /// Those that lie under painted pictures come last.
    under: std.ArrayList(Name) = .empty,
    /// What the shaders read. It is made again when anything in it changes.
    table: std.ArrayList(shaders.Scan) = .empty,
    /// What the game had named when the table was made.
    named: std.ArrayList(bridge.Scan) = .empty,
    is_outdated: bool = true,

    loaded: std.ArrayList(Loaded) = .empty,
    /// Where pictures of the world before are, until new ones take their place.
    left: std.ArrayList(Places) = .empty,
    /// What is read, made again or finished beside the pictures.
    errands: std.ArrayList(*Errand) = .empty,

    pub fn free(self: *Scans, gpa: std.mem.Allocator) void {
        self.endErrands(gpa);
        self.errands.deinit(gpa);
        self.under.deinit(gpa);
        self.table.deinit(gpa);
        self.named.deinit(gpa);
        self.loaded.deinit(gpa);
        self.left.deinit(gpa);
    }

    /// Another world. Whatever it does not need gives its places to others.
    pub fn change(self: *Scans, gpa: std.mem.Allocator, shelf: ?Shelf, of_world: []const bridge.Scan) !void {
        self.shelf = shelf;
        self.of_world = of_world;
        self.is_outdated = true;
        self.under.clearRetainingCapacity();
        self.endErrands(gpa);
        for (self.loaded.items) |known| {
            if (known.first) |first| try self.left.append(gpa, .{ .first = first, .count = known.count });
        }
        self.loaded.clearRetainingCapacity();
    }

    pub fn prepare(self: *Scans, shot: *const drawing.Shot) !shaders.At(shaders.Scan) {
        const named = shot.shared.namedScans();
        if (named.len + self.of_world.len == 0) {
            self.is_outdated = false;
            return .nowhere;
        }
        const shelf = self.shelf orelse return error.NoFolderOfMaterials;

        var brought: usize = 0;
        while (brought < enough_for_one_picture) brought += try self.showNext(shot) orelse break;
        try self.bringNew(shot.gpa, shelf);
        if (self.areShown()) try self.remakeNext(shot, shelf);
        if (!self.isCurrent(named)) try self.remember(shot, shelf, named);

        const list = shot.room.take(shaders.Scan, self.table.items.len) orelse return error.NoRoom;
        @memcpy(list.items, self.table.items);
        return list.address;
    }

    /// Whether all that were named when the last picture was made are on the GPU.
    pub fn areShown(self: *const Scans) bool {
        return !self.is_outdated and self.countArrived() == self.loaded.items.len;
    }

    /// Whether they will not become any finer.
    pub fn areFinest(self: *const Scans) bool {
        return self.areShown() and self.errands.items.len == 0 and self.nextRough() == null;
    }

    /// How many of them, from 0 to 1.
    pub fn share(self: *const Scans) f32 {
        if (self.areShown()) return 1;
        return @as(f32, @floatFromInt(self.countArrived())) / @as(f32, @floatFromInt(@max(1, self.loaded.items.len)));
    }

    fn countArrived(self: *const Scans) usize {
        var count: usize = 0;
        for (self.loaded.items) |known| count += @intFromBool(known.state == .arrived);
        return count;
    }

    fn nextRough(self: *const Scans) ?usize {
        for (self.loaded.items, 0..) |known, which| if (known.is_rough) return which;
        return null;
    }

    /// Shows what one errand has brought, and gives how many bytes of it go to the GPU. Nothing when none has come back.
    fn showNext(self: *Scans, shot: *const drawing.Shot) !?usize {
        const errand = for (self.errands.items, 0..) |errand, number| {
            if (errand.is_done.load(.acquire)) break self.errands.swapRemove(number);
        } else return null;
        defer errand.end(shot.gpa);

        const known = &self.loaded.items[errand.which];
        if (known.state != .arrived) self.takePlaces(known);
        known.state = .arrived;
        const made = errand.made orelse return 0;
        try self.show(shot, errand.which, made);
        return made.withoutLargest(known.halvings).head.size();
    }

    fn bringNew(self: *Scans, gpa: std.mem.Allocator, shelf: Shelf) !void {
        for (self.loaded.items, 0..) |*known, which| {
            if (self.errands.items.len >= most_coming) return;
            if (known.state != .waiting) continue;
            try self.send(gpa, shelf, which, .bring);
            known.state = .coming;
        }
    }

    fn takePlaces(self: *Scans, known: *Loaded) void {
        for (self.left.items, 0..) |places, number| {
            if (places.count < known.head.part_count) continue;
            known.first = places.first;
            known.count = places.count;
            _ = self.left.swapRemove(number);
            return;
        }
    }

    fn isCurrent(self: *const Scans, named: []const bridge.Scan) bool {
        return !self.is_outdated and std.mem.eql(u8, std.mem.sliceAsBytes(self.named.items), std.mem.sliceAsBytes(named));
    }

    /// Loads what is new, and makes the table.
    fn remember(self: *Scans, shot: *const drawing.Shot, shelf: Shelf, named: []const bridge.Scan) !void {
        const known_before = self.loaded.items.len;
        for ([_][]const bridge.Scan{ named, self.of_world }) |scans_of_one| {
            for (scans_of_one) |*scan| _ = try self.load(shot.gpa, shelf, scan.name, scan.wide);
        }
        self.under.clearRetainingCapacity();
        var which: usize = 0;
        while (which < self.loaded.items.len) : (which += 1) {
            const head = self.loaded.items[which].head;
            for ([_]Name{ head.over, head.second }) |name| {
                if (name[0] == 0 or self.placeUnder(name) != null) continue;
                const other = try self.load(shot.gpa, shelf, name, 0);
                other.wide = other.head.wide;
                try self.under.append(shot.gpa, name);
            }
        }
        self.fit(known_before, if (shot.gpu.strong) room_when_strong else room_when_weak);

        try self.table.resize(shot.gpa, bridge.max_scans + self.of_world.len + self.under.items.len);
        @memset(self.table.items, std.mem.zeroes(shaders.Scan));
        for (named, self.table.items[0..named.len]) |scan, *entry| entry.* = self.entryOf(scan);
        for (self.of_world, self.table.items[bridge.max_scans..][0..self.of_world.len]) |scan, *entry| entry.* = self.entryOf(scan);
        for (self.under.items, self.table.items[bridge.max_scans + self.of_world.len ..]) |name, *entry| {
            const wide = self.loaded.items[self.find(name).?].head.wide;
            entry.* = self.entryOf(.{ .name = name, .wide = wide, .colors = .matched });
        }
        self.named.clearRetainingCapacity();
        try self.named.appendSlice(shot.gpa, named);
        self.is_outdated = false;
    }

    fn entryOf(self: *const Scans, scan: bridge.Scan) shaders.Scan {
        const known = self.loaded.items[self.find(scan.name).?];
        var entry = known.describe(scan);
        entry.over = self.placeUnder(known.head.over) orelse shaders.no_scan;
        entry.second = if (known.head.has_glass != 0) shaders.old_glass else self.placeUnder(known.head.second) orelse shaders.no_scan;
        return entry;
    }

    fn placeUnder(self: *const Scans, name: Name) ?u32 {
        for (self.under.items, 0..) |known, which| {
            if (std.mem.eql(u8, &known, &name)) return @intCast(bridge.max_scans + self.of_world.len + which);
        }
        return null;
    }

    fn find(self: *const Scans, name: Name) ?usize {
        for (self.loaded.items, 0..) |known, which| if (std.mem.eql(u8, &known.name, &name)) return which;
        return null;
    }

    /// Only finds out what it is. `show` brings its pictures to the GPU.
    fn load(self: *Scans, gpa: std.mem.Allocator, shelf: Shelf, name: Name, wide: f32) !*Loaded {
        if (self.find(name)) |which| return &self.loaded.items[which];
        const text = scans.textOf(&name);
        var new: Loaded = .{ .name = name, .wide = wide, .stamp = shelf.stampOf(text) };
        // What is wrong with it is told there, and the match goes on.
        if (shelf.prepare(&.{text})) |_| new.head = shelf.headOf(text) orelse new.head else |_| {}
        try self.loaded.append(gpa, new);
        return &self.loaded.items[self.loaded.items.len - 1];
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
        for (self.loaded.items) |known| sum += known.onGpu().size();
        return sum;
    }

    fn show(self: *Scans, shot: *const drawing.Shot, which: usize, made: Packed) !void {
        const known = &self.loaded.items[which];
        const has_places = known.count >= made.head.part_count;
        const first = if (has_places) known.first.? else @as(u32, @intCast(shot.bindings.pictures.items.len));
        for (0..made.head.part_count) |part| {
            const picture = pictureOf(made.withoutLargest(known.halvings), @fromBackingInt(@as(u2, @intCast(part))));
            if (has_places) {
                try shot.bindings.replacePicture(shot.gpu, first + @as(u32, @intCast(part)), picture);
            } else {
                try shot.bindings.addPicture(shot.gpa, shot.gpu, picture);
            }
        }
        known.head = made.head;
        known.first = first;
        known.is_rough = made.head.missing > known.halvings;
        if (!has_places) known.count = made.head.part_count;
        self.is_outdated = true;
    }

    /// What somebody has changed goes first. Each picture looks at one of them, and then for one that is still rough.
    fn remakeNext(self: *Scans, shot: *const drawing.Shot, shelf: Shelf) !void {
        if (self.errands.items.len >= mostRemade() or self.loaded.items.len == 0) return;

        const which = shot.count % self.loaded.items.len;
        const known = &self.loaded.items[which];
        const stamp = shelf.stampOf(scans.textOf(&known.name)) orelse known.stamp;
        if (stamp != known.stamp and !self.isOnErrand(which)) {
            // A picture that is only half saved cannot be read. It gets another stamp when the rest comes.
            known.stamp = stamp;
            return self.send(shot.gpa, shelf, which, .make_again);
        }

        const rough = self.nextRough() orelse return;
        self.loaded.items[rough].is_rough = false;
        try self.send(shot.gpa, shelf, rough, .finish);
    }

    fn send(self: *Scans, gpa: std.mem.Allocator, shelf: Shelf, which: usize, task: Errand.Task) !void {
        try self.errands.ensureUnusedCapacity(gpa, 1);
        self.errands.appendAssumeCapacity(try .start(gpa, shelf, self.loaded.items[which].name, which, task));
    }

    fn isOnErrand(self: *const Scans, which: usize) bool {
        for (self.errands.items) |errand| if (errand.which == which) return true;
        return false;
    }

    fn endErrands(self: *Scans, gpa: std.mem.Allocator) void {
        for (self.errands.items) |errand| errand.end(gpa);
        self.errands.clearRetainingCapacity();
    }
};

/// Most of the computer belongs to the match.
fn mostRemade() usize {
    return @max(1, (std.Thread.getCpuCount() catch 1) / 4);
}

fn pictureOf(made: Packed.Smaller, part: Part) drawing.Picture {
    return .{
        .width = made.head.width,
        .height = made.head.height,
        .levels = made.head.levels,
        .format = if (part == .color) .packed_colors else .packed_pairs,
        .bytes = made.part(part),
    };
}

/// Gets one of them on a thread of its own, because that takes longer than a picture may.
const Errand = struct {
    thread: std.Thread,
    shelf: Shelf,
    name: Name,
    which: usize,
    task: Task,
    is_done: std.atomic.Value(bool) = .init(false),
    /// Nothing when it could not be made. What is wrong with it was told, and what is there stays.
    made: ?Packed = null,

    const Task = enum { bring, make_again, finish };

    fn start(gpa: std.mem.Allocator, shelf: Shelf, name: Name, which: usize, task: Task) !*Errand {
        const self = try gpa.create(Errand);
        errdefer gpa.destroy(self);
        self.* = .{ .thread = undefined, .shelf = shelf, .name = name, .which = which, .task = task };
        self.thread = try std.Thread.spawn(.{}, run, .{self});
        return self;
    }

    fn run(self: *Errand) void {
        self.made = self.make() catch null;
        self.is_done.store(true, .release);
    }

    fn make(self: *Errand) !Packed {
        const name = scans.textOf(&self.name);
        switch (self.task) {
            .bring => {},
            .make_again => try self.shelf.prepare(&.{name}),
            .finish => try self.shelf.finish(name),
        }
        return self.shelf.read(name);
    }

    fn end(self: *Errand, gpa: std.mem.Allocator) void {
        self.thread.join();
        if (self.made) |made| made.free(self.shelf.gpa);
        gpa.destroy(self);
    }
};
