//! Boxes and capsules that fall, push each other, lie still, and hang together at joints.
//!
//! Each step is cut into short parts, and in each part every joint and contact is corrected once, like a stiff spring that cannot
//! swing. That holds long chains and piles together at a small fixed price, and what was needed is remembered for the next step.
const std = @import("std");
const math = @import("math");
const Body = @import("body.zig").Body;
const Contact = @import("contacts.zig").Contact;
const fluid = @import("fluid.zig");
const Hull = @import("hull.zig").Hull;
const Links = @import("links.zig").Links;
const Memory = @import("contacts.zig").Memory;
const Mover = @import("mover.zig").Mover;
const Pace = @import("pace.zig").Pace;
const joints = @import("joints.zig");
const touch = @import("touch.zig");
const walls = @import("walls.zig");
const Bounds = walls.Bounds;
const Joint = joints.Joint;
const V3 = math.V3;
const splat = math.splat;

/// Two things this near to each other are looked at, even when neither moves.
const margin = 0.02;

/// Nothing is faster, in metres each second.
const fastest = 100;

/// What sleeps wakes up when it is touched by something faster than this.
const waking_speed = 0.15;

/// What needs longer than so many seconds to get this far away falls asleep.
const still_within = 0.01;
const still_seconds = 0.5;

/// So many bodies in a row are looked at to find out what is stuck.
const longest_chain = 8;

/// How fast something round stops to roll, in radians each second, each second.
const rolling_brake = 4;

/// How much there can be at once. A body has up to 4 contacts with each thing it touches. When there is no place left for a contact,
/// bodies go through each other, before they go through the world.
pub const Limits = struct { bodies: u15, joints: u15, contacts: u16 };

pub const BodyId = enum(u16) { _ };

/// Plain data without pointers: a copy is a second world that goes on in exactly the same way.
pub fn Bodies(comptime limits: Limits) type {
    return extern struct {
        gravity: [3]f32 = .{ 0, -9.81, 0 },
        list: [limits.bodies]Body = undefined,
        states: [limits.bodies]State = @splat(.empty),
        stillness: [limits.bodies]Stillness = undefined,
        /// It was put somewhere, and has not been free of all walls since then.
        may_be_stuck: [limits.bodies]bool = @splat(false),

        joints: [limits.joints]Joint = undefined,
        joint_count: u32 = 0,

        memories: [limits.contacts]Memory = undefined,
        memory_count: u32 = 0,

        const Self = @This();
        /// The place of the world in the list of movers.
        const ground = limits.bodies;

        /// What a step scribbles on. Nothing in it is needed afterwards, so one is enough for any number of worlds.
        pub const Paper = struct {
            movers: [limits.bodies + 1]Mover,
            hulls: [limits.bodies]Hull,
            bounds: [limits.bodies]Bounds,
            order: [limits.bodies]u16,
            pairs: [limits.contacts]Pair,
            walls: walls.Walls,
            contacts: [limits.contacts]Contact,
            working: [limits.joints]joints.Working,
            memories: [limits.contacts]Memory,
            groups: [limits.bodies]u16,
            joints_of: Store(limits.joints),
            memories_of: Store(limits.contacts),

            fn Store(comptime count: usize) type {
                return struct { first: [limits.bodies]u32, next: [count * 2]u32, things: [count * 2]u32 };
            }
        };

        /// Null when there is no place left.
        pub fn add(self: *Self, body: Body) ?BodyId {
            for (&self.states, 0..) |*state, index| {
                if (state.* != .empty) continue;
                self.list[index] = body;
                self.startMoving(@intCast(index));
                self.may_be_stuck[index] = true;
                return @fromBackingInt(@intCast(index));
            }
            return null;
        }

        /// Its joints go with it.
        pub fn remove(self: *Self, id: BodyId) void {
            const body = @backingInt(id);
            self.wake(id);
            self.states[body] = .empty;

            var left: u32 = 0;
            for (self.joints[0..self.joint_count]) |joint| {
                if (joint.a == body or joint.b == body) continue;
                self.joints[left] = joint;
                left += 1;
            }
            self.joint_count = left;

            left = 0;
            for (self.memories[0..self.memory_count]) |memory| {
                if (memory.a == body or memory.b == body) continue;
                self.memories[left] = memory;
                left += 1;
            }
            self.memory_count = left;
        }

        /// `a` carries `b`: when `b` is put into a wall, it slips out toward `a`. Two bodies that are joined do not touch each other.
        /// False when there is no place left.
        pub fn join(self: *Self, a: BodyId, b: BodyId, hold: joints.Hold) bool {
            if (self.joint_count == self.joints.len) return false;
            const body_a = @backingInt(a);
            const body_b = @backingInt(b);
            self.joints[self.joint_count] = .init(body_a, body_b, &self.list[body_a], &self.list[body_b], hold);
            self.joint_count += 1;
            self.wake(a);
            self.wake(b);
            return true;
        }

        pub fn get(self: *const Self, id: BodyId) *const Body {
            return &self.list[@backingInt(id)];
        }

        /// To change anything about a body. It wakes up.
        pub fn change(self: *Self, id: BodyId) *Body {
            self.wake(id);
            self.may_be_stuck[@backingInt(id)] = true;
            return &self.list[@backingInt(id)];
        }

        pub fn isAsleep(self: *const Self, id: BodyId) bool {
            return self.states[@backingInt(id)] == .asleep;
        }

        /// Something hits a body at a point of the world. `strength` is mass times speed: a ball of 0.5 kg at 10 m/s gives 5.
        pub fn hit(self: *Self, id: BodyId, at: V3, direction: V3, strength: f32) void {
            self.wake(id);
            const body = &self.list[@backingInt(id)];
            var mover: Mover = .of(body, true);
            mover.push(at - mover.position, math.normalize(direction) * splat(strength));
            body.velocity = mover.velocity;
            body.spin = mover.spin;
        }

        /// So much faster it goes and spins from now on.
        pub fn jolt(self: *Self, id: BodyId, faster: V3, spun: V3) void {
            const body = &self.list[@backingInt(id)];
            const is_felt = math.length(faster) + math.length(spun) > 0.01;
            if (!is_felt) return;
            self.wake(id);
            body.velocity = @as(V3, body.velocity) + faster;
            body.spin = @as(V3, body.spin) + spun;
        }

        /// Wakes a body, and everything that sleeps and leans on it.
        pub fn wake(self: *Self, id: BodyId) void {
            const body = @backingInt(id);
            const was_asleep = self.states[body] == .asleep;
            self.startMoving(body);
            if (!was_asleep) return;

            var is_woken: [limits.bodies + 1]bool = @splat(false);
            is_woken[body] = true;
            var goes_on = true;
            while (goes_on) {
                goes_on = false;
                for (self.joints[0..self.joint_count]) |joint| goes_on = self.wakeNext(&is_woken, joint.a, joint.b) or goes_on;
                for (self.memories[0..self.memory_count]) |memory| goes_on = self.wakeNext(&is_woken, memory.a, memory.b) or goes_on;
            }
        }

        fn wakeNext(self: *Self, is_woken: []bool, a: u16, b: u16) bool {
            if (is_woken[a] == is_woken[b]) return false;
            const other = if (is_woken[a]) b else a;
            if (other == ground or self.states[other] != .asleep) return false;
            is_woken[other] = true;
            self.startMoving(other);
            return true;
        }

        /// The world has changed between these corners.
        pub fn wakeBetween(self: *Self, low: V3, high: V3) void {
            for (self.states, 0..) |state, index| {
                if (state != .asleep) continue;
                const bounds = boundsOf(&self.list[index], &.of(&self.list[index], false), 0);
                if (bounds.overlap(.{ .low = low, .high = high })) self.wake(@fromBackingInt(@intCast(index)));
            }
        }

        fn startMoving(self: *Self, body: u16) void {
            self.states[body] = .awake;
            self.stillness[body] = .{ .position = self.list[body].position, .rotation = self.list[body].rotation };
        }

        /// Lets everything swim that is in a fluid. Belongs before each step. `world.fluid(place)` gives the `Fluid` of a place, or null.
        pub fn swim(self: *Self, world: anytype, seconds: f32) void {
            for (&self.list, self.states, 0..) |*body, state, index| {
                if (state == .empty) continue;
                var mover: Mover = .of(body, true);
                const inside = fluid.carry(&mover, body.form, world, self.gravity, seconds);
                if (inside == 0) continue;

                // What lies on the ground below may sleep on, but at the surface nothing is ever still.
                if (state == .asleep) {
                    if (inside == 1) continue;
                    self.wake(@fromBackingInt(@intCast(index)));
                }
                body.velocity = mover.velocity;
                body.spin = mover.spin;
            }
        }

        /// Moves everything on by `seconds`. `world` is what `slide` takes.
        pub fn step(self: *Self, paper: *Paper, world: anytype, seconds: f32) void {
            if (std.mem.findScalar(State, &self.states, .awake) == null) return;

            var joints_of: Links = .init(&paper.joints_of.first, &paper.joints_of.next, &paper.joints_of.things);
            for (self.joints[0..self.joint_count], 0..) |joint, index| {
                joints_of.add(joint.a, index);
                joints_of.add(joint.b, index);
            }

            paper.movers[ground] = .{};
            for (0..limits.bodies) |body| if (self.states[body] != .empty) self.prepare(paper, body, seconds);

            var pairs = self.findPairs(paper, &joints_of);
            if (self.wakeTouched(paper, pairs, seconds)) pairs = self.findPairs(paper, &joints_of);

            var contacts: std.ArrayList(Contact) = .initBuffer(&paper.contacts);
            for (0..limits.bodies) |body| {
                if (self.states[body] == .awake) self.touchWorld(paper, world, &joints_of, @intCast(body), seconds, &contacts);
            }
            for (pairs) |pair| self.touchEachOther(paper, pair, seconds, &contacts);
            self.remember(paper, contacts.items);

            self.solve(paper, contacts.items, .of(seconds));

            self.brakeRolling(paper, contacts.items, seconds);
            for (0..limits.bodies) |body| if (self.states[body] == .awake) self.store(paper, world, body);
            self.keepMemories(paper, contacts.items);
            self.fallAsleep(paper, contacts.items, seconds);
        }

        fn prepare(self: *const Self, paper: *Paper, body: usize, seconds: f32) void {
            const is_awake = self.states[body] == .awake;
            const own = &self.list[body];
            const mover = &paper.movers[body];
            mover.* = .of(own, is_awake);
            paper.bounds[body] = boundsOf(own, mover, seconds);
            if (is_awake) setHull(&paper.hulls[body], own, mover);
        }

        fn findPairs(self: *const Self, paper: *Paper, joints_of: *const Links) []const Pair {
            var order: std.ArrayList(u16) = .initBuffer(&paper.order);
            for (self.states, 0..) |state, body| if (state != .empty) order.appendAssumeCapacity(@intCast(body));
            std.mem.sortUnstable(u16, order.items, @as([]const Bounds, &paper.bounds), startsEarlier);

            var pairs: std.ArrayList(Pair) = .initBuffer(&paper.pairs);
            for (order.items, 1..) |one, following| {
                for (order.items[following..]) |other| {
                    if (paper.bounds[other].low[0] > paper.bounds[one].high[0]) break;
                    if (self.states[one] != .awake and self.states[other] != .awake) continue;
                    if (!paper.bounds[one].overlap(paper.bounds[other]) or self.areJoined(joints_of, one, other)) continue;

                    for ([2]u16{ one, other }) |body| {
                        if (self.states[body] == .asleep) setHull(&paper.hulls[body], &self.list[body], &paper.movers[body]);
                    }
                    pairs.appendBounded(.{ .a = @min(one, other), .b = @max(one, other) }) catch return pairs.items;
                }
            }
            return pairs.items;
        }

        fn areJoined(self: *const Self, joints_of: *const Links, a: u16, b: u16) bool {
            var around = joints_of.of(a);
            while (around.next()) |index| {
                if (self.joints[index].a == b or self.joints[index].b == b) return true;
            }
            return false;
        }

        fn wakeTouched(self: *Self, paper: *Paper, pairs: []const Pair, seconds: f32) bool {
            var has_woken = false;
            for (pairs) |pair| {
                const a_sleeps = self.states[pair.a] == .asleep;
                const b_sleeps = self.states[pair.b] == .asleep;
                if (a_sleeps == b_sleeps) continue;

                const awake = if (a_sleeps) pair.b else pair.a;
                const asleep = if (a_sleeps) pair.a else pair.b;
                if (paper.movers[awake].fastestPoint(self.list[awake].form) < waking_speed) continue;
                if (self.touchOf(paper, pair, margin * 0.5).count == 0) continue;

                self.wake(@fromBackingInt(@intCast(asleep)));
                has_woken = true;
            }
            if (!has_woken) return false;

            for (0..limits.bodies) |body| if (self.states[body] == .awake) self.prepare(paper, body, seconds);
            return true;
        }

        fn touchOf(self: *const Self, paper: *const Paper, pair: Pair, within: f32) touch.Touch {
            return touch.find(
                .{ .hull = &paper.hulls[pair.a], .radius = self.list[pair.a].form.radius },
                .{ .hull = &paper.hulls[pair.b], .radius = self.list[pair.b].form.radius },
                within,
            );
        }

        fn touchEachOther(self: *const Self, paper: *Paper, pair: Pair, seconds: f32, contacts: *std.ArrayList(Contact)) void {
            const a = &self.list[pair.a];
            const b = &self.list[pair.b];
            const mover_a = &paper.movers[pair.a];
            const mover_b = &paper.movers[pair.b];

            const nearer = math.length(mover_a.velocity - mover_b.velocity) + mover_a.turningSpeed(a.form) + mover_b.turningSpeed(b.form);
            const found = self.touchOf(paper, pair, margin + nearer * seconds);
            const surface: Contact.Surface = .{ .friction = @sqrt(a.friction * b.friction), .bounce = @max(a.bounce, b.bounce) };
            addContacts(paper, pair, found, surface, contacts);
        }

        fn touchWorld(
            self: *Self,
            paper: *Paper,
            world: anytype,
            joints_of: *const Links,
            index: u16,
            seconds: f32,
            contacts: *std.ArrayList(Contact),
        ) void {
            const body = &self.list[index];
            const mover = &paper.movers[index];
            const within = margin + mover.fastestPoint(body.form) * seconds;
            const surface: Contact.Surface = .{ .friction = body.friction, .bounce = body.bounce };
            const own: touch.Solid = .{ .hull = &paper.hulls[index], .radius = body.form.radius };

            paper.walls.find(world, paper.bounds[index]);
            paper.walls.hideFaces(body.form, mover);

            var is_stuck = false;
            for (paper.walls.all()) |*wall| {
                if (self.may_be_stuck[index] and self.reachesThrough(wall, paper, joints_of, index)) {
                    is_stuck = true;
                    continue;
                }
                const found = touch.find(own, .{ .hull = wall, .radius = 0 }, within);
                addContacts(paper, .{ .a = index, .b = ground }, found, surface, contacts);
            }
            self.may_be_stuck[index] = is_stuck;
        }

        /// A body that was put into a wall, or behind it, must not be held there when what carries it is outside. Its joint pulls it
        /// back. So this looks for the wall on the way from its middle through the joint, and on through all that is stuck as well.
        fn reachesThrough(self: *const Self, wall: *const Hull, paper: *const Paper, joints_of: *const Links, index: u16) bool {
            var body = index;
            for (0..longest_chain) |_| {
                const joint = self.carrierOf(joints_of, body) orelse return false;
                const mover = &paper.movers[body];
                const at = mover.position + mover.turned.apply(joint.at_b);
                if (wall.isCrossedBy(mover.position, at)) return true;

                body = joint.a;
                if (!self.may_be_stuck[body]) return false;
            }
            return false;
        }

        fn carrierOf(self: *const Self, joints_of: *const Links, body: u16) ?*const Joint {
            var around = joints_of.of(body);
            while (around.next()) |index| {
                if (self.joints[index].b == body) return &self.joints[index];
            }
            return null;
        }

        fn addContacts(paper: *const Paper, pair: Pair, found: touch.Touch, surface: Contact.Surface, to: *std.ArrayList(Contact)) void {
            for (found.all()) |point| {
                to.appendBounded(.init(&paper.movers, pair.a, pair.b, found.normal, point, surface)) catch return;
            }
        }

        /// Every contact begins with what it needed in the last step.
        fn remember(self: *Self, paper: *Paper, contacts: []Contact) void {
            var memories_of: Links = .init(&paper.memories_of.first, &paper.memories_of.next, &paper.memories_of.things);
            for (self.memories[0..self.memory_count], 0..) |memory, index| memories_of.add(memory.a, index);

            for (contacts) |*contact| {
                var around = memories_of.of(contact.a);
                while (around.next()) |index| {
                    const memory = &self.memories[index];
                    if (!memory.isFor(contact)) continue;
                    memory.giveTo(contact);
                    break;
                }
            }
        }

        fn solve(self: *Self, paper: *Paper, contacts: []Contact, pace: Pace) void {
            const movers = &paper.movers;
            const fall = @as(V3, self.gravity) * splat(pace.seconds);

            for (0..pace.parts) |_| {
                for (movers[0..limits.bodies], self.states) |*mover, state| if (state == .awake) {
                    mover.velocity += fall;
                };

                var working: std.ArrayList(joints.Working) = .initBuffer(&paper.working);
                for (self.joints[0..self.joint_count]) |*joint| {
                    if (self.states[joint.a] == .awake) working.addOneAssumeCapacity().* = .init(joint, movers);
                }

                for (working.items) |*joint| joint.start(movers);
                for (contacts) |*contact| contact.start(movers);
                correctAll(movers, working.items, contacts, &pace, .correct);

                for (movers[0..limits.bodies], self.states) |*mover, state| if (state == .awake) mover.move(pace.seconds);
                correctAll(movers, working.items, contacts, &pace, .settle);
            }
            for (contacts) |*contact| contact.jumpBack(movers);
        }

        /// Whoever is last is right, so that is the world. It stands at the beginning, where it is never left out for lack of space.
        fn correctAll(movers: []Mover, working: []joints.Working, contacts: []Contact, pace: *const Pace, round: Pace.Round) void {
            for (working) |*joint| joint.solve(movers, pace, round);

            var left = contacts.len;
            while (left > 0) : (left -= 1) contacts[left - 1].solve(movers, pace, round);
        }

        /// A capsule on flat ground would roll on for ever.
        fn brakeRolling(self: *const Self, paper: *Paper, contacts: []const Contact, seconds: f32) void {
            const touches_something = &paper.groups;
            @memset(touches_something, 0);
            for (contacts) |contact| {
                if (contact.push == 0) continue;
                touches_something[contact.a] = 1;
                if (contact.b != ground) touches_something[contact.b] = 1;
            }
            for (touches_something, self.states, 0..) |touches, state, body| {
                if (touches == 0 or state != .awake or !self.list[body].form.isRound()) continue;
                paper.movers[body].spin = math.approach(paper.movers[body].spin, @as(V3, @splat(0)), rolling_brake * seconds);
            }
        }

        fn store(self: *Self, paper: *Paper, world: anytype, index: usize) void {
            const body = &self.list[index];
            const mover = &paper.movers[index];
            const speed = math.length(mover.velocity);
            if (speed > fastest) mover.velocity *= splat(fastest / speed);

            body.position = if (self.may_be_stuck[index]) mover.position else stayInside(&paper.walls, world, body, mover.position);
            body.rotation = mover.rotation;
            body.velocity = mover.velocity;
            body.spin = mover.spin;
        }

        fn keepMemories(self: *Self, paper: *Paper, contacts: []const Contact) void {
            var kept: std.ArrayList(Memory) = .initBuffer(&paper.memories);
            for (contacts) |*contact| if (contact.push > 0) kept.appendAssumeCapacity(.of(contact));

            for (self.memories[0..self.memory_count]) |memory| {
                const sleeps = self.states[memory.a] != .awake and (memory.b == ground or self.states[memory.b] != .awake);
                if (sleeps) kept.appendBounded(memory) catch break;
            }
            @memcpy(self.memories[0..kept.items.len], kept.items);
            self.memory_count = @intCast(kept.items.len);
        }

        /// Bodies that touch or are joined fall asleep together, or not at all.
        fn fallAsleep(self: *Self, paper: *Paper, contacts: []const Contact, seconds: f32) void {
            const groups = &paper.groups;
            for (groups, 0..) |*group, body| group.* = @intCast(body);
            for (self.joints[0..self.joint_count]) |joint| unite(groups, joint.a, joint.b);
            for (contacts) |contact| {
                if (contact.push == 0 or contact.b == ground) continue;
                if (self.states[contact.a] == .awake and self.states[contact.b] == .awake) unite(groups, contact.a, contact.b);
            }

            var is_restless: [limits.bodies]bool = @splat(false);
            for (0..limits.bodies) |body| {
                if (self.states[body] != .awake) continue;
                self.stillness[body].look(&self.list[body], seconds);
                if (self.stillness[body].seconds < still_seconds) is_restless[leaderOf(groups, @intCast(body))] = true;
            }

            for (0..limits.bodies) |body| {
                if (self.states[body] != .awake or is_restless[leaderOf(groups, @intCast(body))]) continue;
                self.states[body] = .asleep;
                self.list[body].velocity = @splat(0);
                self.list[body].spin = @splat(0);
            }
        }
    };
}

const State = enum(u8) { empty, awake, asleep };
const Pair = struct { a: u16, b: u16 };

/// Where a body was some time ago, and for how long it has not really moved.
const Stillness = extern struct {
    position: [3]f32,
    rotation: [4]f32,
    seconds: f32 = 0,

    fn look(self: *Stillness, body: *const Body, seconds: f32) void {
        const turned = math.rotation.mul(math.rotation.back(self.rotation), body.rotation);
        const turned_by = 2 * math.length(V3{ turned[0], turned[1], turned[2] }) * body.form.furthest();
        const moved = math.length(@as(V3, body.position) - @as(V3, self.position)) + turned_by;

        self.seconds += seconds;
        if (moved <= still_within) return;

        const only_creeps = self.seconds >= still_seconds;
        self.* = .{
            .position = body.position,
            .rotation = body.rotation,
            .seconds = if (only_creeps) still_seconds else 0,
        };
    }
};

fn setHull(hull: *Hull, body: *const Body, mover: *const Mover) void {
    const half: V3 = body.form.half;
    if (!body.form.isRound()) return hull.setBox(mover.position, mover.turned, half);

    const way = mover.turned.y * splat(half[1]);
    hull.setLine(mover.position - way, mover.position + way);
}

/// Everywhere a body can be within the next `seconds`.
fn boundsOf(body: *const Body, mover: *const Mover, seconds: f32) Bounds {
    const way = mover.velocity * splat(seconds);
    const around = body.form.around(mover.turned) + splat(margin + mover.turningSpeed(body.form) * seconds);
    return .{
        .low = mover.position - around + @min(way, splat(0)),
        .high = mover.position + around + @max(way, splat(0)),
    };
}

fn startsEarlier(bounds: []const Bounds, a: u16, b: u16) bool {
    const low_a = bounds[a].low[0];
    const low_b = bounds[b].low[0];
    return low_a < low_b or (low_a == low_b and a < b);
}

/// Whatever happened, the middle of a body never goes through anything.
fn stayInside(near: *walls.Walls, world: anytype, body: *const Body, to: V3) V3 {
    const from: V3 = body.position;
    const far = math.length(to - from);
    if (far < body.form.thinnest()) return to;

    near.near.find(world, @min(from, to), @max(from, to));
    const wall = near.firstOnWay(from, to) orelse return to;
    return from + math.normalize(to - from) * splat(@max(0, wall - body.form.thinnest()));
}

fn unite(groups: []u16, a: u16, b: u16) void {
    const leader_a = leaderOf(groups, a);
    const leader_b = leaderOf(groups, b);
    groups[@max(leader_a, leader_b)] = @min(leader_a, leader_b);
}

fn leaderOf(groups: []u16, body: u16) u16 {
    var leader = body;
    while (groups[leader] != leader) {
        groups[leader] = groups[groups[leader]];
        leader = groups[leader];
    }
    return leader;
}
