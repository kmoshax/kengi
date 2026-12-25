//! Hair and clothes, the way the VRM description says: every link remembers where its end was, and is pulled back to its rest.
const std = @import("std");
const math = @import("math");
const parts = @import("parts.zig");
const Body = @import("body.zig").Body;
const rotation = math.rotation;
const Q = rotation.Q;
const V3 = math.V3;
const mul = rotation.mul;
const back = rotation.back;
const turn = rotation.turn;
const splat = math.splat;

/// Steps of the same length whatever the frame rate, so hair behaves the same on every computer.
const pace = 1.0 / 60.0;
/// Version 0 of VRM lets the last link swing as if it went on this far.
const last_link = 0.07;

pub const Sway = struct {
    /// Where the end of each link is and was a step ago, in the world.
    ends: []V3,
    ends_before: []V3,
    settled: bool = false,
    ahead: f32 = 0,

    pub fn init(gpa: std.mem.Allocator, link_count: u32) !Sway {
        const ends = try gpa.alloc(V3, link_count);
        errdefer gpa.free(ends);
        return .{ .ends = ends, .ends_before = try gpa.alloc(V3, link_count) };
    }

    pub fn free(self: *Sway, gpa: std.mem.Allocator) void {
        gpa.free(self.ends);
        gpa.free(self.ends_before);
    }

    pub fn step(self: *Sway, body: *Body, dt: f32) void {
        if (!self.settled) self.settle(body);
        self.settled = true;

        self.ahead = @min(self.ahead + dt, 0.1);
        while (self.ahead >= pace) : (self.ahead -= pace) self.swing(body);
        self.hang(body);
    }

    const Each = struct {
        body: *const Body,
        spring: usize = 0,
        link: usize = 0,
        index: usize = 0,

        const Item = struct { index: usize, spring: parts.Spring, link: parts.Link, tail: ?V3 };

        fn next(self: *Each) ?Item {
            const springs = self.body.model.parts.springs;
            while (self.spring < springs.len and self.link == springs[self.spring].links.len) {
                self.spring += 1;
                self.link = 0;
            }
            if (self.spring == springs.len) return null;

            defer self.link += 1;
            defer self.index += 1;
            const spring = springs[self.spring];
            return .{ .index = self.index, .spring = spring, .link = spring.links[self.link], .tail = tailOf(self.body, spring, self.link) };
        }
    };

    /// Where the end of a link rests, seen from the link. The last one of a chain may have none.
    fn tailOf(body: *const Body, spring: parts.Spring, link: usize) ?V3 {
        const model = body.model;
        const node = spring.links[link].node;
        if (link + 1 < spring.links.len) {
            const here = model.rest[node];
            const next = model.rest[spring.links[link + 1].node];
            return turn(back(here.q), next.p - here.p);
        }
        return switch (model.parts.looks_along) {
            .minus_z => math.normalize(@as(V3, model.parts.nodes[node].position)) * splat(last_link),
            .plus_z => null,
        };
    }

    fn settle(self: *Sway, body: *const Body) void {
        var each: Each = .{ .body = body };
        while (each.next()) |item| {
            const here = body.places[item.link.node];
            const end = body.toWorld(here.p + turn(here.q, item.tail orelse V3{ 0, 0, 0 }));
            self.ends[item.index] = end;
            self.ends_before[item.index] = end;
        }
    }

    fn swing(self: *Sway, body: *Body) void {
        const scale = body.model.scale;
        var each: Each = .{ .body = body };
        while (each.next()) |item| {
            const link = item.link;
            const tail = item.tail orelse continue;
            const length = math.length(tail) * scale;
            if (length < 1e-5) continue;

            const begin = body.toWorld(body.places[link.node].p);
            const axis = math.normalize(tail);
            const resting = restingTurn(body, link.node);
            const now = self.ends[item.index];

            const carried = (now - self.ends_before[item.index]) * splat(1 - link.drag);
            const pulled = turn(resting, axis) * splat(link.stiffness * pace * scale);
            const fallen = @as(V3, link.direction) * splat(link.gravity * pace * scale);
            var end = begin + math.normalize(now + carried + pulled + fallen - begin) * splat(length);

            for (item.spring.bumpers) |bumper| {
                const outside = pushedOut(body, bumper, link.radius, end) orelse continue;
                end = begin + math.normalize(outside - begin) * splat(length);
            }
            self.ends_before[item.index] = now;
            self.ends[item.index] = end;
            pointAt(body, link.node, resting, axis, end - begin);
        }
    }

    /// The nearest place outside of a bumper, or nothing when `end` does not touch it.
    fn pushedOut(body: *const Body, bumper: parts.Bumper, radius: f32, end: V3) ?V3 {
        const on = body.places[bumper.node];
        const a = body.toWorld(on.p + turn(on.q, bumper.a));
        const b = body.toWorld(on.p + turn(on.q, bumper.b));
        const line = b - a;
        const along = math.clamp(math.dot(end - a, line) / @max(math.dot(line, line), 1e-9), 0, 1);
        const middle = a + line * splat(along);
        const room = (bumper.radius + radius) * body.model.scale;

        if (math.length(end - middle) >= room) return null;
        return middle + math.normalize(end - middle) * splat(room);
    }

    /// The body has moved since the last step, so every link points at its end again.
    fn hang(self: *Sway, body: *Body) void {
        var each: Each = .{ .body = body };
        while (each.next()) |item| {
            const tail = item.tail orelse continue;
            if (math.length(tail) < 1e-5) continue;
            const node = item.link.node;
            const way = self.ends[item.index] - body.toWorld(body.places[node].p);
            pointAt(body, node, restingTurn(body, node), math.normalize(tail), way);
        }
    }

    fn restingTurn(body: *const Body, node: usize) Q {
        const rest: Q = body.model.parts.nodes[node].rotation;
        return mul(mul(rotation.ry(body.yaw), body.above(node).q), rest);
    }

    /// Moves the node and all that hangs on it, before the next link of the chain is worked out.
    fn pointAt(body: *Body, node: usize, resting: Q, axis: V3, way: V3) void {
        const nodes = body.model.parts.nodes;
        const rest: Q = nodes[node].rotation;
        body.turns[node] = mul(rest, rotation.between(axis, math.normalize(turn(back(resting), way))));
        body.placeNode(node);

        for (nodes[node + 1 ..], node + 1..) |below, n| {
            const hangs_on_it = (below.parent orelse 0) >= node and below.parent != null;
            if (!hangs_on_it) break;
            body.placeNode(n);
        }
    }
};
