//! Looks at everything that moves by physics and tells what cannot be: things in walls or outside of the world, things that jump, and
//! things that never lie still.
const std = @import("std");
const math = @import("math");
const physics = @import("physics");
const Shared = @import("bridge").Shared;
const Look = @import("watch").Look;
const Watch = @import("watch").Watch;
const TurnedBox = physics.TurnedBox;
const V3 = math.V3;
const splat = math.splat;

/// Faster than that is a jump, in metres each second.
const fastest = 25;
/// Whoever goes further at once was put somewhere else by the game.
const longest_jump = 1;
/// The deepest that anything may fall.
const deepest = 500;

/// What stays within so many metres for so many seconds, with nobody beside it, should lie still.
const home_reach = 0.1;
const patience = 4;

pub const Things = struct {
    gpa: std.mem.Allocator,
    seen: std.AutoHashMapUnmanaged(u32, Seen) = .empty,

    /// One of its corners, because that also moves when it only turns.
    const Seen = struct { corner: V3, home: V3, depth: f32, way: f32 = 0, seconds: f32 = 0 };

    pub fn free(self: *Things) void {
        self.seen.deinit(self.gpa);
    }

    /// In another level everything is somewhere else.
    pub fn forget(self: *Things) void {
        self.seen.clearRetainingCapacity();
    }

    pub fn look(self: *Things, shared: *Shared, watch: *Watch, dt: f32) !void {
        for (shared.movingThings()) |*thing| {
            const examiner: Examiner = .{ .thing = thing, .shared = shared, .watch = watch };
            if (!examiner.hasPlace()) continue;

            const corner = thing.corners()[0];
            const depth = examiner.depthInWalls();
            const known = try self.seen.getOrPut(self.gpa, thing.key);
            if (known.found_existing) examiner.follow(known.value_ptr, corner, dt) else known.value_ptr.* = .{ .corner = corner, .home = corner, .depth = depth };

            // Whoever made the level may have hung it into a wall.
            examiner.tell("a thing is inside a wall", if (thing.is_fixed) depth - known.value_ptr.depth else depth, 0.06);
        }
    }
};

/// One thing in one picture.
const Examiner = struct {
    thing: *const TurnedBox,
    shared: *Shared,
    watch: *Watch,

    fn tell(self: Examiner, what: []const u8, amount: f32, limit: f32) void {
        const seen: Look = .{ .what = what, .amount = amount, .limit = limit, .at = self.thing.middle(), .who = self.thing.key };
        const fault = self.watch.look(seen) orelse return;
        const corners = self.thing.corners();
        for (0..corners.len) |from| {
            for ([3]usize{ 1, 2, 4 }) |axis| {
                if (from & axis == 0) fault.line(corners[from], corners[from | axis]);
            }
        }
    }

    fn hasPlace(self: Examiner) bool {
        const middle = self.thing.middle();
        const is_somewhere = std.math.isFinite(math.length(middle)) and
            self.shared.rayToWhatStays(middle, .{ 0, -1, 0 }, deepest) < deepest;
        self.tell("a thing is outside of the world", if (is_somewhere) 0 else 1, 0);
        return is_somewhere;
    }

    /// Nothing solid is between the middle and a corner.
    fn depthInWalls(self: Examiner) f32 {
        const middle = self.thing.middle();
        var deep: f32 = 0;
        for (self.thing.corners()) |corner| {
            const far = math.length(corner - middle);
            deep = @max(deep, far - self.shared.rayToWhatStays(middle, math.normalize(corner - middle), far));
        }
        return deep;
    }

    fn follow(self: Examiner, seen: *Things.Seen, corner: V3, dt: f32) void {
        const moved = math.length(corner - seen.corner);
        seen.corner = corner;
        seen.way += moved;
        seen.seconds += dt;
        if (moved < longest_jump) self.tell("a thing jumps", moved - fastest * dt, 0.06);

        const has_left = math.length(corner - seen.home) > home_reach;
        if (has_left or self.thing.has_visitor) seen.* = .{ .corner = corner, .home = corner, .depth = seen.depth };
        if (seen.seconds > patience) self.tell("a thing never lies still", seen.way / seen.seconds, 0.05);
    }
};
