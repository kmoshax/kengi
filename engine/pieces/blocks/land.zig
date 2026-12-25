const std = @import("std");
const math = @import("math");
const bridge = @import("bridge");
const vk = @import("vulkan");
const drawing = @import("drawing");
const layout = @import("blocks").layout;
const Cells = @import("blocks").Cells;
const max_kinds = @import("blocks").max_kinds;
const faces = @import("faces.zig");
const Page = @import("pages.zig").Page;
const Pages = @import("pages.zig").Pages;
const Place = faces.Place;
const Shared = bridge.Shared;
const V3 = math.V3;
const c = vk.c;

/// Blocks in each direction that are made together.
const side = 32;
/// Parts that can be drawn in one picture.
const max_seen = 512;

const Part = struct {
    solid: std.ArrayList(Page) = .empty,
    clear: std.ArrayList(Page) = .empty,
    lamps: std.ArrayList(V3) = .empty,
    outdated: bool = true,
};

/// A world of blocks on the GPU, as the faces that can be seen. Only the part around a change is made again.
pub const Land = struct {
    gpa: std.mem.Allocator,
    pages: Pages,
    /// Every block, for light to travel through. The GPU reads it while single bytes change, which is harmless.
    cells: vk.Buffer(u8),
    kinds: vk.Buffer(layout.Kind),
    size: [3]i32,
    parts: []Part,
    /// How many parts there are in each direction.
    counts: [3]usize,
    /// The water beyond the edge of the world.
    sea: ?Page = null,

    version: ?u32 = null,
    /// How many of the changes were taken over.
    changes: u32 = 0,
    /// The picture in which something last changed.
    changed: u64 = 0,

    pub fn init(gpa: std.mem.Allocator, gpu: *vk.Gpu, world: Cells) !Land {
        const size: @Vector(3, usize) = @intCast(@as(Place, world.size));
        const counts: [3]usize = size / @as(@Vector(3, usize), @splat(side));
        const parts = try gpa.alloc(Part, counts[0] * counts[1] * counts[2]);
        @memset(parts, .{});
        return .{
            .gpa = gpa,
            .pages = try .init(gpa, gpu),
            .cells = try .init(gpu, world.total(), .gpu),
            .kinds = try .init(gpu, max_kinds, .gpu),
            .size = world.size,
            .parts = parts,
            .counts = counts,
        };
    }

    pub fn free(self: *Land, gpu: *vk.Gpu) void {
        self.pages.free(self.gpa, gpu);
        self.cells.free(gpu);
        self.kinds.free(gpu);
        for (self.parts) |*part| {
            part.solid.deinit(self.gpa);
            part.clear.deinit(self.gpa);
            part.lamps.deinit(self.gpa);
        }
        self.gpa.free(self.parts);
    }

    /// Follows what the game did. `count` is the number of this picture.
    pub fn update(self: *Land, shared: *Shared, count: u64) !void {
        const share = &shared.pieces.blocks;
        const ledger = &shared.ledger;
        const world = share.walls(&ledger.bytes);
        const change_count = @atomicLoad(u32, &ledger.change_count, .acquire);
        @memcpy(self.kinds.items, &share.kinds);
        self.pages.collect(count);

        const is_another_world = self.version != ledger.version or change_count < self.changes;
        if (is_another_world) {
            self.version = ledger.version;
            @memcpy(self.cells.items, ledger.bytes[0..ledger.size]);
            for (self.parts) |*part| part.outdated = true;
            try self.makeSea(world, count);
        } else {
            for (ledger.changes[self.changes..change_count]) |change| self.take(world, change);
        }
        if (is_another_world or change_count > self.changes) self.changed = count;
        self.changes = change_count;

        for (self.parts, 0..) |*part, number| if (part.outdated) try self.remake(world, part, number, count);
    }

    /// Faces and shaded corners of the neighbours change too.
    fn take(self: *Land, world: Cells, change: bridge.Change) void {
        self.cells.items[change.at] = change.now;

        const x, const y, const z = world.placeOf(change.at);
        for ([_]i32{ -1, 1 }) |dx| for ([_]i32{ -1, 1 }) |dy| for ([_]i32{ -1, 1 }) |dz| {
            const near = Place{ x + dx, y + dy, z + dz };
            if (world.holds(near[0], near[1], near[2])) self.parts[self.partOf(near)].outdated = true;
        };
    }

    fn partOf(self: *const Land, place: Place) usize {
        const x, const y, const z = @as([3]usize, @as(@Vector(3, usize), @intCast(place)));
        return x / side + self.counts[0] * (y / side + self.counts[1] * (z / side));
    }

    fn cornerOf(self: *const Land, part: usize) Place {
        const x = part % self.counts[0];
        const y = part / self.counts[0] % self.counts[1];
        const z = part / self.counts[0] / self.counts[1];
        return .{ @intCast(x * side), @intCast(y * side), @intCast(z * side) };
    }

    fn remake(self: *Land, world: Cells, part: *Part, number: usize, count: u64) !void {
        part.outdated = false;
        part.lamps.clearRetainingCapacity();
        for ([_]*std.ArrayList(Page){ &part.solid, &part.clear }) |pages| {
            for (pages.items) |page| try self.pages.giveBack(self.gpa, page, count);
            pages.clearRetainingCapacity();
        }

        const corner = self.cornerOf(number);
        for (0..side) |z| for (0..side) |x| for (0..side) |y| {
            try self.addBlock(world, part, corner + Place{ @intCast(x), @intCast(y), @intCast(z) });
        };
    }

    fn addBlock(self: *Land, world: Cells, part: *Part, place: Place) !void {
        const kind = world.at[world.index(place[0], place[1], place[2])];
        if (kind == 0) return;
        if (world.kinds[kind].glow > 0) try part.lamps.append(self.gpa, world.middle(place));

        const pages = if (faces.isClear(world, kind)) &part.clear else &part.solid;
        for (0..faces.side_count) |number| {
            const face = faces.faceOf(world, place, kind, number) orelse continue;
            const page = try self.pageWithRoom(pages) orelse return;
            self.pages.write(page, face);
        }
    }

    fn pageWithRoom(self: *Land, pages: *std.ArrayList(Page)) !?*Page {
        const has_room = pages.items.len > 0 and pages.items[pages.items.len - 1].count < Page.size;
        if (!has_room) try pages.append(self.gpa, self.pages.take() orelse return null);
        return &pages.items[pages.items.len - 1];
    }

    /// If there is water at the corner of the world, it goes on forever.
    fn makeSea(self: *Land, world: Cells, count: u64) !void {
        if (self.sea) |old| try self.pages.giveBack(self.gpa, old, count);
        self.sea = null;

        var y = world.size[1] - 1;
        while (y >= 0 and world.get(0, y, 0) == 0) y -= 1;
        const kind = world.get(0, y, 0);
        if (kind == 0 or world.kinds[kind].surface != .water) return;

        var page = self.pages.take() orelse return;
        for (0..4) |piece| self.pages.write(&page, faces.seaFace(piece, y, kind));
        self.sea = page;
    }

    pub fn describe(self: *const Land) layout.Land {
        return .{
            .cells = self.cells.address.as(u32),
            .kinds = self.kinds.address,
            .faces = self.pages.faces.address,
            .size = self.size,
        };
    }

    /// Draws every page that can be seen: near ones first, but what is see-through from far to near.
    pub fn draw(self: *const Land, canvas: *const drawing.Canvas, stage: drawing.Stage) void {
        const commands = canvas.commands;
        const clear = stage == .clear;
        if (clear) if (self.sea) |page| Pages.draw(commands, page);

        var order: [max_seen]Seen = undefined;
        const view: drawing.View = .{ .frame = canvas.frame, .shadow = stage == .shadow };
        for (self.whatIsSeen(view, clear, &order)) |seen| {
            const part = &self.parts[seen.part];
            for ((if (clear) part.clear else part.solid).items) |page| Pages.draw(commands, page);
        }
    }

    const Seen = struct {
        distance: f32,
        part: u16,

        fn comesFirst(far_first: bool, a: Seen, b: Seen) bool {
            return if (far_first) a.distance > b.distance else a.distance < b.distance;
        }
    };

    fn whatIsSeen(self: *const Land, view: drawing.View, clear: bool, out: *[max_seen]Seen) []const Seen {
        const half = math.splat(side * 0.5);
        const world_corner = (Cells{ .size = self.size }).corner();

        var count: usize = 0;
        for (self.parts, 0..) |part, number| {
            const pages = if (clear) part.clear else part.solid;
            if (pages.items.len == 0 or count == out.len) continue;
            const middle = @as(V3, @floatFromInt(self.cornerOf(number))) + half + world_corner;
            const distance = view.sees(middle, math.length(half)) orelse continue;
            out[count] = .{ .distance = distance, .part = @intCast(number) };
            count += 1;
        }

        const seen = out[0..count];
        std.sort.pdq(Seen, seen, clear, Seen.comesFirst);
        return seen;
    }
};
