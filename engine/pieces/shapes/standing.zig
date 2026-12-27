//! Shapes that stay where they are. All that can be known of them is found out once, and a picture only asks which bunches somebody sees.
const std = @import("std");
const math = @import("math");
const shaders = @import("shaders");
const vk = @import("vulkan");
const drawing = @import("drawing");
const layout = @import("shapes").layout;
const Still = @import("shapes").Still;
const placing = @import("placing.zig");
const Portion = @import("shelf.zig").Portion;
const Ball = drawing.Ball;
const Thing = shaders.Thing;
const V3 = math.V3;

/// Those that stand in the same square of the ground are looked at together.
const square_wide = 64;
/// Whoever is farther away does not miss their shadows, unless they are in the picture too.
const shadows_end = 70;

pub const Way = enum { solid, clear };

pub const Standing = struct {
    /// What this knows, and who told it.
    told_by: ?*const Still = null,
    telling: u32 = 0,
    placed: vk.Buffer(layout.Placed) = .{},
    things: std.MultiArrayList(One) = .empty,
    bunches: std.EnumArray(Way, []const Bunch) = .initFill(&.{}),
    gone: Still.Gone = @splat(0),
    is_shown: bool = false,
    arena: ?std.heap.ArenaAllocator = null,

    /// `coarsest` is that of the thing when it is not gone.
    const One = struct { thing: Thing, number: u32, coarsest: f32 };

    pub fn free(self: *Standing, gpu: *vk.Gpu) void {
        self.placed.free(gpu);
        if (self.arena) |arena| arena.deinit();
        self.* = .{};
    }

    pub fn follow(self: *Standing, gpa: std.mem.Allocator, gpu: *vk.Gpu, still: *const Still, shapes: []const []const Portion) !void {
        self.is_shown = still.is_shown;
        if (!still.is_shown) return;
        if (self.told_by != still or self.telling != still.telling) try self.learn(gpa, gpu, still, shapes);
        if (!std.mem.eql(u64, &self.gone, &still.gone)) self.leaveOut(&still.gone);
    }

    /// Adds those that somebody may see now.
    pub fn add(self: *const Standing, shot: *const drawing.Shot, way: Way) !void {
        if (!self.is_shown) return;
        for (self.bunches.get(way)) |*bunch| {
            if (bunch.isSeen(shot.frame)) try shot.things.add(self.things.items(.thing)[bunch.first..][0..bunch.count]);
        }
    }

    fn learn(self: *Standing, gpa: std.mem.Allocator, gpu: *vk.Gpu, still: *const Still, shapes: []const []const Portion) !void {
        self.free(gpu);
        self.arena = .init(gpa);
        const arena = self.arena.?.allocator();
        var scratch: std.heap.ArenaAllocator = .init(gpa);
        defer scratch.deinit();

        const shown = still.all();
        self.placed = try .init(gpu, @max(1, shown.len), .gpu);
        var found: std.ArrayList(Found) = .empty;
        for (shown, self.placed.items[0..shown.len], still.numbers[0..shown.len], 0..) |one, *place, number, count| {
            const pose = placing.poseOf(one);
            place.* = .{ .now = pose, .before = pose, .is_in_front = 0, .dye = one.dye };
            for (shapes[one.shape]) |portion| try found.append(scratch.allocator(), .{
                .thing = placing.thingOf(one, layout.max_shown + count, portion, placing.ballOf(portion, pose)),
                .number = number,
                .key = .{ .way = if (portion.is_clear) .clear else .solid, .square = squareOf(one.at), .finest = one.finest, .coarsest = one.coarsest },
            });
        }
        std.mem.sort(Found, found.items, {}, Found.isBefore);

        try self.things.ensureTotalCapacity(arena, found.items.len);
        for (found.items) |one| self.things.appendAssumeCapacity(.{ .thing = one.thing, .number = one.number, .coarsest = one.thing.coarsest });
        for (std.enums.values(Way)) |way| self.bunches.set(way, try bunchesOf(arena, found.items, way));

        self.told_by = still;
        self.telling = still.telling;
        self.is_shown = true;
    }

    /// No pixel shows less than nothing, so what is gone is never drawn.
    fn leaveOut(self: *Standing, gone: *const Still.Gone) void {
        self.gone = gone.*;
        const all = self.things.slice();
        for (all.items(.thing), all.items(.number), all.items(.coarsest)) |*thing, number, coarsest| {
            const is_gone = gone[number / 64] >> @intCast(number % 64) & 1 != 0;
            thing.coarsest = if (is_gone) 0 else coarsest;
        }
    }
};

/// Things that stand close together and are drawn in the same way, from equally far away.
const Bunch = struct {
    first: u32,
    count: u32,
    ball: Ball,
    finest: f32,
    coarsest: f32,

    fn of(first: usize, all: []const Found) Bunch {
        var low: V3 = @splat(std.math.inf(f32));
        var high: V3 = @splat(-std.math.inf(f32));
        var coarsest: f32 = 0;
        for (all) |one| {
            low = @min(low, @as(V3, one.thing.middle) - math.splat(one.thing.radius));
            high = @max(high, @as(V3, one.thing.middle) + math.splat(one.thing.radius));
            coarsest = @max(coarsest, one.thing.coarsest);
        }
        const ball: Ball = .{ .middle = (low + high) * math.splat(0.5), .radius = math.length(high - low) * 0.5 };
        return .{ .first = @intCast(first), .count = @intCast(all.len), .ball = ball, .finest = all[0].key.finest, .coarsest = coarsest };
    }

    /// By the picture, or near enough for its shadow. The GPU looks at each thing in it again.
    fn isSeen(self: *const Bunch, frame: *const shaders.Frame) bool {
        const far = math.length(self.ball.middle - @as(V3, frame.eye));
        if (far - self.ball.radius < shadows_end) return true;

        const is_drawn = pixelAt(frame, far - self.ball.radius) < self.coarsest and pixelAt(frame, far + self.ball.radius) >= self.finest;
        return is_drawn and (drawing.View{ .frame = frame }).sees(self.ball.middle, self.ball.radius) != null;
    }
};

/// A thing before it has its place among the others.
const Found = struct {
    thing: Thing,
    number: u32,
    key: Key,

    /// Whatever is alike in this comes into the same bunch.
    const Key = struct { way: Way, square: [2]i32, finest: f32, coarsest: f32 };

    fn isBefore(_: void, one: Found, other: Found) bool {
        return order(one.key, other.key) == .lt;
    }

    fn order(one: Key, other: Key) std.math.Order {
        const ways = std.math.order(@backingInt(one.way), @backingInt(other.way));
        if (ways != .eq) return ways;
        for (one.square, other.square) |mine, its| if (mine != its) return std.math.order(mine, its);
        if (one.finest != other.finest) return std.math.order(one.finest, other.finest);
        return std.math.order(one.coarsest, other.coarsest);
    }
};

/// Those of one way follow each other in `all`.
fn bunchesOf(arena: std.mem.Allocator, all: []const Found, way: Way) ![]const Bunch {
    var bunches: std.ArrayList(Bunch) = .empty;
    var first: usize = 0;
    while (first < all.len) {
        var end = first + 1;
        while (end < all.len and Found.order(all[first].key, all[end].key) == .eq) end += 1;
        if (all[first].key.way == way) try bunches.append(arena, .of(first, all[first..end]));
        first = end;
    }
    return bunches.items;
}

fn squareOf(at: [3]f32) [2]i32 {
    return .{ @intFromFloat(@floor(at[0] / square_wide)), @intFromFloat(@floor(at[2] / square_wide)) };
}

/// Metres that a pixel shows so far away.
fn pixelAt(frame: *const shaders.Frame, far: f32) f32 {
    return far * frame.tan_y * 2 / @as(f32, @floatFromInt(frame.drawn[1]));
}
