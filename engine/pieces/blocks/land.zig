const std = @import("std");
const math = @import("math");
const bridge = @import("bridge");
const vk = @import("vulkan");
const drawing = @import("drawing");
const blocks = @import("blocks");
const layout = blocks.layout;
const Crew = @import("crew").Crew;
const Choice = @import("block_choice").Choice;
const Heap = @import("heap.zig").Heap;
const Range = @import("block_choice").Range;
const Node = @import("block_choice").Node;
const Nodes = @import("block_choice").Nodes;
const Places = @import("places.zig").Places;
const Report = @import("report.zig").Report;
const Shape = @import("block_shapes").Shape;
const Wish = @import("block_choice").Wish;
const Key = blocks.Key;
const V3 = math.V3;
const c = vk.c;

/// Faces, or as much of something else, that the GPU has room for.
const heap_size = 12 * 1024 * 1024;
/// Parts that threads make ready to be drawn.
const max_shapes = 24;
const thread_count = 2;
/// So many parts go to the GPU for one picture, which takes less than a millisecond.
const most_uploads = 12;
/// Pictures that a part stays when nobody asks for it, and when there is little room left.
const kept_for = 400;
const kept_when_tight = 40;

/// Something for the threads in the background.
const Job = struct {
    gpa: std.mem.Allocator,
    shape: Shape = .{},

    pub fn do(self: *Job) void {
        self.shape.make(self.gpa) catch @panic("there is no memory left");
    }
};

/// The parts of a world of blocks that the GPU has, and which of them are drawn.
pub const Land = struct {
    gpa: std.mem.Allocator,
    heap: Heap,
    kinds: vk.Buffer(layout.Kind),
    crew: *Crew(Job),
    nodes: Nodes = .empty,
    /// Metres from the eye in which blocks are whole.
    reach: f32,

    chosen: std.ArrayList(*Node) = .empty,
    /// Also those that are about to disappear.
    shown: std.ArrayList(*Node) = .empty,
    wishes: std.ArrayList(Wish) = .empty,
    places: Places = undefined,

    /// Of the game's land, and how many of the changes were followed.
    version: u32 = 0,
    changes: u32 = 0,
    /// The picture in which blocks near the eye last changed.
    changed: u64 = 0,
    report: Report,

    pub fn init(gpa: std.mem.Allocator, io: std.Io, gpu: *vk.Gpu) !Land {
        const crew: *Crew(Job) = try .create(gpa, io, thread_count, max_shapes, .{ .gpa = gpa });
        for (crew.places) |*place| place.job.shape.part = try std.heap.page_allocator.create(blocks.Part);
        return .{
            .gpa = gpa,
            .heap = try .init(gpa, gpu, heap_size),
            .kinds = try .init(gpu, blocks.max_kinds, .gpu),
            .crew = crew,
            .report = .{ .io = io },
            .reach = if (gpu.strong) 192 else 96,
        };
    }

    pub fn free(self: *Land, gpu: *vk.Gpu) void {
        self.crew.stop();
        for (self.crew.places) |*place| {
            std.heap.page_allocator.destroy(place.job.shape.part);
            place.job.shape.free(self.gpa);
        }
        self.crew.destroy(self.gpa);

        var nodes = self.nodes.valueIterator();
        while (nodes.next()) |node| {
            self.gpa.free(node.*.lamps);
            self.gpa.destroy(node.*);
        }
        self.nodes.deinit(self.gpa);
        self.chosen.deinit(self.gpa);
        self.shown.deinit(self.gpa);
        self.wishes.deinit(self.gpa);
        self.heap.free(self.gpa, gpu);
        self.kinds.free(gpu);
    }

    /// Brings what the GPU has nearer to what the eye should see.
    pub fn update(self: *Land, shot: *const drawing.Shot) !void {
        const share = &shot.shared.pieces.blocks;
        const count = shot.count;
        self.report.beginPicture();
        try self.heap.collect(self.gpa, count);
        if (self.version != share.version) self.beginAgain(shot.shared);
        self.followChanges(&shot.shared.ledger);
        try self.fetch(count);

        var choice: Choice = .{
            .nodes = &self.nodes,
            .eye = shot.frame.eye,
            .height = @floatFromInt(share.height),
            .reach = self.reach,
            .version = self.version,
            .changes = self.changes,
            .count = count,
            .now = self.report.now,
            .chosen = &self.chosen,
            .wishes = &self.wishes,
        };
        try choice.make(self.gpa);
        self.fulfil(share);
        try self.dissolve(shot.dt, count);
        self.places = .{ .eye = shot.frame.eye };
        self.report.endPicture();
        if (shot.watch) |watch| self.report.write(watch, &self.nodes, &self.heap, self.isComplete());
    }

    /// Whether there is nothing left to make or to fetch.
    fn isComplete(self: *Land) bool {
        return self.wishes.items.len == 0 and self.crew.next(null) == null;
    }

    /// The game has new code, or the match is another one. What is there stays until everything is made anew.
    fn beginAgain(self: *Land, shared: *const bridge.Shared) void {
        const share = &shared.pieces.blocks;
        self.version = share.version;
        self.changes = @atomicLoad(u32, &shared.ledger.change_count, .acquire);
        @memcpy(self.kinds.items, &share.kinds);
        var nodes = self.nodes.valueIterator();
        while (nodes.next()) |node| node.*.needs = self.changes;
    }

    /// Every part that has something changed in it has to be made again.
    fn followChanges(self: *Land, ledger: *const bridge.Ledger) void {
        const now = @atomicLoad(u32, &ledger.change_count, .acquire);
        for (ledger.changes[self.changes..now], self.changes + 1..) |change, needed| {
            const spot: blocks.Spot = @bitCast(change.at);
            // Faces and shaded corners of the neighbours change too.
            for ([_]i32{ -1, 1 }) |x| for ([_]i32{ -1, 1 }) |z| self.demand(.at(0, spot.x + x, spot.z + z), @intCast(needed));
            for (1..blocks.levels) |level| self.demand(.at(@intCast(level), spot.x, spot.z), @intCast(needed));
        }
        self.changes = now;
    }

    fn demand(self: *Land, key: Key, changes: u32) void {
        if (self.nodes.get(key)) |node| node.needs = changes;
    }

    /// Takes what the threads have made to the GPU.
    fn fetch(self: *Land, count: u64) !void {
        for (0..most_uploads) |_| {
            const job = self.crew.finished() orelse return;
            defer self.crew.release(job);
            const shape = &job.shape;
            const node = self.nodes.get(shape.key) orelse continue;
            node.is_busy = false;
            if (shape.version == self.version) try self.take(node, shape, count);
            if (node.isCurrent(self.version)) if (node.wished) |wished| {
                self.report.came(wished);
                node.wished = null;
            };
        }
    }

    fn take(self: *Land, node: *Node, shape: *const Shape, count: u64) !void {
        const new = &shape.made;
        if (node.made) |*old| if (old.hash == new.hash) {
            old.changes = shape.changes;
            old.version = shape.version;
            old.time = self.report.now;
            return;
        };

        const old = node.made;
        const counts = [4]usize{ new.solid.items.len, new.clear.items.len, new.columns.items.len / 2, new.covers.items.len };
        const ranges = try self.heap.takeAll(self.gpa, counts, count) orelse return;
        self.upload(ranges[0], new.solid.items);
        self.upload(ranges[1], new.clear.items);
        self.upload(ranges[2], new.columns.items);
        self.upload(ranges[3], new.covers.items);

        self.gpa.free(node.lamps);
        node.lamps = &.{};
        node.lamps = try self.gpa.dupe(V3, new.lamps.items);
        node.made = .{
            .solid = ranges[0],
            .solid_count = @intCast(new.solid.items.len),
            .clear = ranges[1],
            .clear_count = @intCast(new.clear.items.len),
            .columns = ranges[2],
            .covers = ranges[3],
            .top = new.top,
            .changes = shape.changes,
            .version = shape.version,
            .hash = new.hash,
            .time = self.report.now,
        };
        if (old) |made| try self.giveBack(made, count);
        if (old != null and node.key.level == 0) self.changed = count;
    }

    fn upload(self: *Land, range: Range, items: anytype) void {
        const bytes = std.mem.sliceAsBytes(items);
        @memcpy(std.mem.sliceAsBytes(self.heap.memory.items[range.first..])[0..bytes.len], bytes);
    }

    fn giveBack(self: *Land, made: Node.Made, count: u64) !void {
        for ([_]Range{ made.solid, made.clear, made.columns, made.covers }) |range| try self.heap.giveBack(self.gpa, range, count);
    }

    /// Gives the threads what the game has made already, and tells the game what to make next.
    fn fulfil(self: *Land, share: *blocks.Share) void {
        for (self.wishes.items) |wish| {
            const node = wish.node;
            const place = share.store.find(node.key);
            const is_there = place != null and share.store.changes[place.?] >= node.needs;
            if (!is_there) {
                share.wish(.{ .key = node.key, .changes = node.needs });
                continue;
            }

            const job = self.crew.idle() orelse continue;
            const shape = &job.shape;
            shape.key = node.key;
            shape.kinds = &share.kinds;
            shape.version = self.version;
            shape.changes = share.store.changes[place.?];
            shape.part.copyFrom(&share.store.parts[place.?]);
            node.is_busy = true;
            self.crew.give(job, 0);
        }
    }

    /// Lets parts appear and disappear, and forgets those that nobody asked for in a long time.
    fn dissolve(self: *Land, seconds: f32, count: u64) !void {
        self.shown.clearRetainingCapacity();
        var forgotten: std.ArrayList(Key) = .empty;
        defer forgotten.deinit(self.gpa);

        const stays: u64 = if (self.heap.isTight()) kept_when_tight else kept_for;
        var nodes = self.nodes.valueIterator();
        while (nodes.next()) |pointer| {
            const node = pointer.*;
            node.dissolve(seconds);
            if (node.made != null and node.amount > 0) try self.shown.append(self.gpa, node);
            const is_forgotten = node.asked + stays < count and !node.is_busy and node.amount == 0;
            if (is_forgotten) try forgotten.append(self.gpa, node.key);
        }

        for (forgotten.items) |key| {
            const node = self.nodes.fetchRemove(key).?.value;
            if (node.made) |made| try self.giveBack(made, count);
            self.gpa.free(node.lamps);
            self.gpa.destroy(node);
        }
    }

    /// Writes down for the shaders what is drawn where. Nothing when there is no room.
    pub fn describe(self: *Land, room: *drawing.Room, height: u32) ?layout.Land {
        const parts = room.take(layout.Part, @max(1, self.shown.items.len)) orelse return null;
        for (self.shown.items, 0..) |node, number| {
            const made = node.made.?;
            parts.items[number] = .{
                .corner = node.key.corner(),
                .level = node.key.level,
                .top = made.top,
                .columns = made.columns.first * 2,
                .covers = made.covers.first,
                .amount = node.amount,
            };
        }
        const memory = self.heap.memory.address;
        return .{
            .kinds = self.kinds.address,
            .faces = memory,
            .columns = memory.as(u32),
            .covers = memory.as(layout.Cover),
            .parts = parts.address,
            .places = self.places.write(room, self.shown.items) orelse return null,
            .height = height,
            .level_count = blocks.levels,
        };
    }

    pub const Which = enum { whole, dissolving };

    /// Near parts come first, but what is see-through goes from far to near.
    pub fn draw(self: *const Land, canvas: *const drawing.Canvas, stage: drawing.Stage, which: Which) void {
        const clear = stage == .clear;

        var order: [max_seen]Seen = undefined;
        for (self.whatIsSeen(canvas.sight(), stage, which, &order)) |seen| {
            const made = self.shown.items[seen.part].made.?;
            if (clear) {
                drawFaces(canvas.commands, made.clear.first, made.clear_count, seen.part);
            } else drawFaces(canvas.commands, made.solid.first, made.solid_count, seen.part);
        }
    }

    const max_seen = 4096;
    const Seen = struct {
        distance: f32,
        part: u16,

        fn comesFirst(far_first: bool, a: Seen, b: Seen) bool {
            return if (far_first) a.distance > b.distance else a.distance < b.distance;
        }
    };

    fn whatIsSeen(self: *const Land, view: drawing.View, stage: drawing.Stage, which: Which, out: *[max_seen]Seen) []const Seen {
        var count: usize = 0;
        for (self.shown.items, 0..) |node, number| {
            const is_wanted = switch (stage) {
                .shadow => node.is_chosen,
                .solid => (node.amount < 1) == (which == .dissolving),
                .shadow_in_front, .late, .stain => false,
                .clear => node.made.?.clear_count > 0 and node.is_chosen,
            };
            if (!is_wanted or count == out.len) continue;
            const distance = view.sees(node.middle(), node.radius()) orelse continue;
            out[count] = .{ .distance = distance, .part = @intCast(number) };
            count += 1;
        }

        const seen = out[0..count];
        std.mem.sortUnstable(Seen, seen, stage == .clear, Seen.comesFirst);
        return seen;
    }
};

/// The shader makes six corners for each face, and finds the part by the number of the copy.
fn drawFaces(commands: c.VkCommandBuffer, first: u32, count: u32, part: u32) void {
    vk.device.CmdDraw(commands, count * 6, 1, first * 6, part);
}
