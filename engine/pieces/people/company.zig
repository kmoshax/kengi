//! Everyone who can be seen, and how they move from picture to picture. It draws nothing, so that a match without a graphics card has
//! the same bodies.
const std = @import("std");
const math = @import("math");
const Watch = @import("watch").Watch;
const Around = @import("gaze.zig").Around;
const Sight = @import("gaze.zig").Sight;
const Body = @import("body.zig").Body;
const Together = @import("crew").Together;
const Model = @import("model.zig").Model;
const Pile = @import("limp.zig").Pile;
const DrawBody = @import("share.zig").DrawBody;
const Share = @import("share.zig").Share;
const max_bodies = @import("share.zig").max_bodies;
const TurnedBox = @import("physics").TurnedBox;
const V3 = math.V3;

/// A body that was not shown for so many pictures is forgotten.
const patience = 600;

/// They help whoever draws. More of them would only wait for each other.
const helpers = 3;

/// The eye that sees this picture. Nobody in it has this key.
const viewer = std.math.maxInt(u32);

pub const Company = struct {
    models: []const Model,
    /// Everyone who was shown lately.
    bodies: std.AutoHashMapUnmanaged(Key, *Body) = .empty,
    pile: *Pile,
    together: Together,
    /// Pictures so far.
    count: u64 = 0,

    const Key = struct { model: u32, key: u32 };

    /// What bodies need to know about one picture.
    pub const Moment = struct {
        /// Seconds since the last one.
        dt: f32,
        eye: V3,
        /// Toward the sun or the moon, and how high the sun is, from -1 to 1.
        light: V3,
        day: f32,
        things: []const TurnedBox,
        /// Whom to tell what looks wrong. Nothing when nobody asked.
        watch: ?*Watch,
    };

    /// The models must live as long as this does.
    pub fn init(gpa: std.mem.Allocator, io: std.Io, models: []const Model) !Company {
        const pile: *Pile = try .create(gpa);
        errdefer gpa.destroy(pile);
        return .{ .models = models, .pile = pile, .together = try .begin(gpa, io, helpers) };
    }

    pub fn free(self: *Company, gpa: std.mem.Allocator) void {
        var each = self.bodies.valueIterator();
        while (each.next()) |body| freeBody(gpa, body.*);
        self.bodies.deinit(gpa);
        gpa.destroy(self.pile);
        self.together.end(gpa);
    }

    fn freeBody(gpa: std.mem.Allocator, body: *Body) void {
        body.free(gpa);
        gpa.destroy(body);
    }

    /// Moves everyone who is shown now.
    pub fn move(self: *Company, gpa: std.mem.Allocator, looks: []const DrawBody, world: anytype, moment: Moment) !void {
        self.count += 1;
        self.leaveUnseen();
        self.pile.notice(moment.things);

        var sights: [max_bodies + 1]Sight = undefined;
        const around: Around = .{ .sights = self.findSights(&sights, moment.eye, looks), .light = moment.light, .day = moment.day };
        var room: [max_bodies]?*Body = undefined;
        const bodies = room[0..looks.len];
        for (looks, bodies) |look, *body| body.* = if (look.model < self.models.len) try self.join(gpa, look) else null;

        // Whoever stands has nothing to do with the pile, so it can move meanwhile.
        const steps: Steps(@TypeOf(world)) = .{ .looks = looks, .bodies = bodies, .around = around, .world = world, .pile = self.pile, .dt = moment.dt };
        self.together.each(1 + looks.len, &steps, Steps(@TypeOf(world)).do);
        for (0..looks.len) |number| if (steps.isInPile(number)) steps.move(number);

        if (moment.watch) |watch| for (looks, bodies) |look, found| {
            const body = found orelse continue;
            body.examination.look(body, look, world, watch, moment.dt, moment.eye);
        };
        if (self.count % 256 == 0) self.forgetOld(gpa);
    }

    /// Tells the game where everybody lies who is limp now.
    pub fn tellWhoLies(self: *const Company, share: *Share) void {
        share.fallen_count = 0;
        for (share.shown()) |look| {
            const body = self.bodyOf(look) orelse continue;
            if (body.limp == null) continue;
            share.fallen[share.fallen_count] = .{ .key = look.key, .hips = body.middle() };
            share.fallen_count += 1;
        }
    }

    /// The body of somebody who was moved, and nothing when there is no such model.
    pub fn bodyOf(self: *const Company, look: DrawBody) ?*Body {
        return self.bodies.get(.{ .model = look.model, .key = look.key });
    }

    /// They are in this picture.
    fn join(self: *Company, gpa: std.mem.Allocator, look: DrawBody) !*Body {
        const body = self.bodyOf(look) orelse try self.make(gpa, look);
        body.was_there = body.last_used + 1 == self.count;
        body.last_used = self.count;
        return body;
    }

    fn make(self: *Company, gpa: std.mem.Allocator, look: DrawBody) !*Body {
        try self.bodies.ensureUnusedCapacity(gpa, 1);
        const body = try gpa.create(Body);
        errdefer gpa.destroy(body);
        body.* = try .init(gpa, &self.models[look.model], look.key);
        self.bodies.putAssumeCapacity(.{ .model = look.model, .key = look.key }, body);
        return body;
    }

    /// What everybody can look at: who watches, and the faces of all others, above all of those who talk or run.
    fn findSights(self: *const Company, out: []Sight, eye: V3, looks: []const DrawBody) []const Sight {
        out[0] = .{ .who = viewer, .at = eye, .pull = 1.3 };
        var count: usize = 1;
        for (looks) |look| {
            // Whoever sees their own arms is the viewer.
            if (look.only_arms) continue;
            const body = self.bodyOf(look) orelse continue;
            const talks: f32 = @reduce(.Max, @as(@Vector(5, f32), look.mouth));
            out[count] = .{ .who = look.key, .at = body.eyes(), .pull = 1 + 3 * talks + 0.25 * @min(math.length(@as(V3, look.velocity)), 6) };
            count += 1;
        }
        return out[0..count];
    }

    /// Whoever was not in the last picture leaves the pile, so that there is always a place for everyone who is. They may be
    /// anywhere when they are seen again.
    fn leaveUnseen(self: *Company) void {
        var each = self.bodies.valueIterator();
        while (each.next()) |body| {
            if (body.*.last_used + 1 < self.count) body.*.vanish(self.pile);
        }
    }

    fn forgetOld(self: *Company, gpa: std.mem.Allocator) void {
        var old: [64]Key = undefined;
        var old_count: usize = 0;
        var each = self.bodies.iterator();
        while (each.next()) |entry| {
            const is_old = entry.value_ptr.*.last_used + patience < self.count;
            if (!is_old or old_count == old.len) continue;
            old[old_count] = entry.key_ptr.*;
            old_count += 1;
        }
        for (old[0..old_count]) |key| freeBody(gpa, self.bodies.fetchRemove(key).?.value);
    }
};

/// Everything that moves in one picture. Each job writes only to a body of its own, or to the pile.
fn Steps(comptime World: type) type {
    return struct {
        looks: []const DrawBody,
        bodies: []const ?*Body,
        around: Around,
        world: World,
        pile: *Pile,
        dt: f32,

        const Self = @This();

        fn do(self: *const Self, job: usize) void {
            if (job == 0) return self.pile.step(self.world, self.dt);
            if (!self.isInPile(job - 1)) self.move(job - 1);
        }

        /// Whether they lie there, or fall or stand up now.
        fn isInPile(self: *const Self, number: usize) bool {
            const body = self.bodies[number] orelse return false;
            return body.limp != null or self.looks[number].limp;
        }

        fn move(self: *const Self, number: usize) void {
            const body = self.bodies[number] orelse return;
            body.step(self.looks[number], self.around, self.world, self.pile, self.dt);
        }
    };
}
