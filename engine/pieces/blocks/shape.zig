//! Makes what the GPU needs out of one part of the land.
const std = @import("std");
const hot = @import("hot");
const math = @import("math");
const blocks = @import("blocks");
const Cover = blocks.layout.Cover;
const Face = blocks.layout.Face;
const column_start_bits = blocks.layout.column_start_bits;
const merging = @import("merging.zig");
const Rectangle = merging.Rectangle;
const Side = merging.Side;
const Key = blocks.Key;
const Run = blocks.Run;
const V3 = math.V3;
const wide = blocks.wide;

const Place = @Vector(3, i32);
const units = [3]Place{ .{ 1, 0, 0 }, .{ 0, 1, 0 }, .{ 0, 0, 1 } };
const open_sky = [_]Run{.{ .kind = 0, .last = blocks.highest - 1 }};

pub const Shape = struct {
    /// What goes in.
    part: *blocks.Part = undefined,
    key: Key = .none,
    changes: u32 = 0,
    version: u32 = 0,
    kinds: *const [blocks.max_kinds]blocks.Kind = undefined,

    made: Made = .{},
    solid: std.ArrayList(Rectangle) = .empty,
    clear: std.ArrayList(Rectangle) = .empty,

    /// What comes out.
    const Made = struct {
        solid: std.ArrayList(Face) = .empty,
        clear: std.ArrayList(Face) = .empty,
        /// As `Part.columns` in layout.zig describes it.
        columns: std.ArrayList(u32) = .empty,
        covers: std.ArrayList(Cover) = .empty,
        lamps: std.ArrayList(V3) = .empty,
        top: u32 = 0,
        hash: u64 = 0,
    };

    pub fn free(self: *Shape, gpa: std.mem.Allocator) void {
        const made = &self.made;
        inline for (.{ &self.solid, &self.clear, &made.solid, &made.clear, &made.columns, &made.covers, &made.lamps }) |list| list.deinit(gpa);
    }

    pub const make = hot.function("Shape.make", makeNow);

    fn makeNow(self: *Shape, gpa: std.mem.Allocator) std.mem.Allocator.Error!void {
        const made = &self.made;
        inline for (.{ &self.solid, &self.clear, &made.solid, &made.clear, &made.columns, &made.covers, &made.lamps }) |list| list.clearRetainingCapacity();

        made.hash = self.part.hash();
        try self.packColumns(gpa);
        if (self.key.level > 0) try self.packCovers(gpa);
        for (0..wide) |z| for (0..wide) |x| try self.addColumn(gpa, @intCast(x), @intCast(z));
        try merging.merge(gpa, self.solid.items, &made.solid);
        try merging.merge(gpa, self.clear.items, &made.clear);
    }

    fn packColumns(self: *Shape, gpa: std.mem.Allocator) !void {
        const columns = &self.made.columns;
        self.made.top = 0;
        var start: u32 = 0;
        for (0..wide) |z| for (0..wide) |x| {
            const runs = self.part.column(@intCast(x), @intCast(z));
            const top: u32 = @intCast(self.part.heightAt(@intCast(x), @intCast(z)));
            try columns.append(gpa, start | top << column_start_bits);
            start += @intCast(runs.len);
            self.made.top = @max(self.made.top, top);
        };
        try columns.append(gpa, start);

        const first_run = columns.items.len * 2;
        // An even count, because the GPU gets them as pairs.
        try columns.appendNTimes(gpa, 0, (start + 1) / 2 | 1);
        const halves: []Run = @ptrCast(columns.items);
        var next = first_run;
        for (0..wide) |z| for (0..wide) |x| {
            const runs = self.part.column(@intCast(x), @intCast(z));
            @memcpy(halves[next..][0..runs.len], runs);
            next += runs.len;
        };
    }

    fn packCovers(self: *Shape, gpa: std.mem.Allocator) !void {
        for (0..wide) |z| for (0..wide) |x| try self.made.covers.append(gpa, .{
            .tops = self.part.topsAt(@intCast(x), @intCast(z)),
            .facing = self.facingAt(@intCast(x), @intCast(z)),
        });
    }

    /// Where the land looks to, from the eight columns around one. Those beside it count twice, as Sobel does it in pictures.
    fn facingAt(self: *const Shape, x: i32, z: i32) u32 {
        var rises: @Vector(2, f32) = @splat(0);
        for ([_]i32{ -1, 0, 1 }) |south| for ([_]i32{ -1, 0, 1 }) |east| {
            const height: f32 = @floatFromInt(self.part.heightAt(x + east, z + south));
            rises[0] += height * @as(f32, @floatFromInt(east * (2 - south * south)));
            rises[1] += height * @as(f32, @floatFromInt(south * (2 - east * east)));
        };
        rises /= @splat(@as(f32, @floatFromInt(8 * self.key.scale())));

        const length = @sqrt(1 + @reduce(.Add, rises * rises));
        const numbers: @Vector(2, i16) = @intFromFloat(@round(-rises / @as(@Vector(2, f32), @splat(length)) * @as(@Vector(2, f32), @splat(32767))));
        return @bitCast(numbers);
    }

    fn addColumn(self: *Shape, gpa: std.mem.Allocator, x: i32, z: i32) !void {
        const runs = self.part.column(x, z);
        var low: i32 = 0;
        for (runs, 0..) |run, number| {
            const high = @as(i32, run.last) + 1;
            defer low = high;
            // Water only says where it can be. How it looks is not known here.
            if (run.kind == 0 or self.kinds[run.kind].surface == .water) continue;

            const above = if (number + 1 < runs.len) runs[number + 1].kind else 0;
            const below = if (number > 0) runs[number - 1].kind else 0;
            if (!self.isHidden(run.kind, above)) try self.addShaded(gpa, .{ x, high - 1, z }, 2, if (above == 0) self.coverAt(x, high - 1, z, run.kind) else run.kind);
            if (low > 0 and !self.isHidden(run.kind, below)) try self.addShaded(gpa, .{ x, low, z }, 3, run.kind);
            for ([_]Side{ 0, 1, 4, 5 }) |side| try self.addWall(gpa, .{ x, low, z }, high, side, run.kind);
            if (self.key.level == 0 and self.kinds[run.kind].glow > 0) try self.addLamps(gpa, .{ x, low, z }, high);
        }
    }

    /// What nothing hides of one side, from `place` up to `high`. At the edge of a part also the rest, because the part beside it may
    /// be a coarser one.
    fn addWall(self: *Shape, gpa: std.mem.Allocator, place: Place, high: i32, side: Side, kind: u8) !void {
        const x, var y, const z = place;
        const front = place + toward(side);
        const is_edge = front[0] < 0 or front[2] < 0 or front[0] >= wide or front[2] >= wide;
        const needs_skirt = is_edge and !self.isClear(kind);
        if (needs_skirt and self.key.level > 0) return self.addPlain(gpa, place, high, side, kind);

        for ([_][]const Run{ self.part.column(front[0], front[2]), &open_sky }) |runs| for (runs) |run| {
            const end = @min(high, @as(i32, run.last) + 1);
            if (end <= y) continue;
            const is_hidden = self.isHidden(kind, run.kind);
            if (is_hidden) {
                if (needs_skirt) try self.addPlain(gpa, .{ x, y, z }, end, side, kind);
            } else if (self.key.level > 0) {
                try self.addPlain(gpa, .{ x, y, z }, end, side, kind);
            } else for (@intCast(y)..@intCast(end)) |at| try self.addShaded(gpa, .{ x, @intCast(at), z }, side, kind);
            y = end;
        };
    }

    /// A step of far columns that is not higher than they are wide belongs to a slope, so its side shows what lies on top.
    fn addPlain(self: *Shape, gpa: std.mem.Allocator, place: Place, high: i32, side: Side, kind: u8) !void {
        const x, const y, const z = place;
        const border = std.math.clamp(self.part.heightAt(x, z) - self.key.scale(), y, high);
        try self.addFlat(gpa, place, border, side, kind);
        try self.addFlat(gpa, .{ x, border, z }, high, side, self.coverAt(x, border, z, kind));
    }

    fn addFlat(self: *Shape, gpa: std.mem.Allocator, place: Place, high: i32, side: Side, kind: u8) !void {
        if (high <= place[1]) return;
        var rectangle = rectangleAt(place, side, .{ .kind = kind });
        rectangle.more_high = @intCast(high - place[1] - 1);
        try self.add(gpa, rectangle);
    }

    /// Kind 0 stands for the cover of a far column. Lamps shine through it.
    fn coverAt(self: *const Shape, x: i32, y: i32, z: i32, kind: u8) u8 {
        const is_covered = self.key.level > 0 and y >= self.part.heightAt(x, z) - self.key.scale();
        return if (is_covered and self.kinds[kind].glow == 0) 0 else kind;
    }

    fn addShaded(self: *Shape, gpa: std.mem.Allocator, place: Place, side: Side, kind: u8) !void {
        const is_shaded = self.key.level == 0 and !self.isClear(kind);
        const look: Rectangle.Look = if (is_shaded) self.shadedLook(place, side, kind) else .{ .kind = kind };
        try self.add(gpa, rectangleAt(place, side, look));
    }

    fn add(self: *Shape, gpa: std.mem.Allocator, rectangle: Rectangle) !void {
        const list = if (self.isClear(rectangle.look.kind)) &self.clear else &self.solid;
        try list.append(gpa, rectangle);
    }

    fn addLamps(self: *Shape, gpa: std.mem.Allocator, place: Place, high: i32) !void {
        const corner_x, const corner_z = self.key.corner();
        for (@intCast(place[1])..@intCast(high)) |y| {
            const lamp = Place{ corner_x + place[0], @intCast(y), corner_z + place[2] };
            try self.made.lamps.append(gpa, @as(V3, @floatFromInt(lamp)) + math.splat(0.5));
        }
    }

    /// How much of the sky each corner sees past its neighbours, and which edges stick out.
    fn shadedLook(self: *const Shape, place: Place, side: Side, kind: u8) Rectangle.Look {
        const axis = side / 2;
        const front = place + toward(side);
        const across = units[(axis + 1) % 3];
        const along = units[(axis + 2) % 3];
        var look: Rectangle.Look = .{ .kind = kind, .corners = 0 };

        for (0..4) |corner| {
            const first = if (corner & 1 == 1) across else -across;
            const second = if (corner & 2 == 2) along else -along;
            const walls = self.blocksView(front + first) + self.blocksView(front + second);
            const open: u8 = if (walls == 2) 0 else 3 - walls - self.blocksView(front + first + second);
            look.corners |= open << @intCast(2 * corner);
        }
        for ([4]Place{ -across, across, -along, along }, 0..) |beside, edge| {
            const sticks_out = self.blocksView(place + beside) + self.blocksView(front + beside) == 0;
            if (sticks_out) look.round |= @as(u4, 1) << @intCast(edge);
        }
        return look;
    }

    /// 1 when nothing can be seen through the block there.
    fn blocksView(self: *const Shape, place: Place) u8 {
        const kind = self.kindAt(place);
        return @intFromBool(kind != 0 and !self.kinds[kind].clear());
    }

    fn kindAt(self: *const Shape, place: Place) u8 {
        return if (place[1] < 0) 0 else blocks.kindAt(self.part.column(place[0], place[2]), place[1]);
    }

    fn isHidden(self: *const Shape, kind: u8, neighbour: u8) bool {
        return neighbour != 0 and (neighbour == kind or !self.kinds[neighbour].clear());
    }

    /// Drawn after everything else. A lamp is glass that shines, and is drawn like a solid block. So is all glass far away.
    fn isClear(self: *const Shape, kind: u8) bool {
        return self.key.level == 0 and self.kinds[kind].clear() and self.kinds[kind].glow == 0;
    }
};

fn toward(side: Side) Place {
    return if (side % 2 == 0) units[side / 2] else -units[side / 2];
}

fn rectangleAt(place: Place, side: Side, look: Rectangle.Look) Rectangle {
    const x, const y, const z = @as([3]u8, @as(@Vector(3, u8), @intCast(place)));
    return switch (side / 2) {
        0 => .{ .side = side, .look = look, .plane = x, .wide = @intCast(z), .high = y },
        1 => .{ .side = side, .look = look, .plane = y, .wide = @intCast(z), .high = x },
        else => .{ .side = side, .look = look, .plane = z, .wide = @intCast(x), .high = y },
    };
}
