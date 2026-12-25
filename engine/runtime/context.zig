//! What the functions of an entity can do. The game compiler writes calls to these.
const std = @import("std");
const kit = @import("kit");
const bridge = @import("bridge");
const math = @import("math");
const worlds = @import("world.zig");
const Shared = bridge.Shared;
const World = worlds.World;
const indexOf = worlds.indexOf;

pub fn Context(comptime game: type) type {
    return struct {
        const Self = @This();
        world: *World(game),
        shared: *Shared,
        slot: u16,
        me: bool = false,
        input: kit.Input = .{},
        /// Different for every entity.
        key: u32 = 0,
        /// Predicting on a player's own computer: nobody else may be changed.
        quiet: bool = false,
        removed: bool = false,
        /// What the player saw when pressing the keys. Reading others looks here, so a shot that was on target
        /// on the player's screen is on target on the server too.
        seen: *World(game),

        pub fn id(self: *const Self, comptime T: type) kit.Id(T) {
            return self.world.pool(T).idOf(self.slot);
        }

        pub fn read(self: *const Self, comptime T: type, which: kit.Id(T)) ?*const T {
            return self.seen.pool(T).get(which);
        }

        pub fn all(self: *const Self, comptime T: type) Iterator(T) {
            return .{ .pool = self.seen.pool(T) };
        }

        pub fn send(self: *Self, comptime T: type, to: kit.Id(T), event: anytype) void {
            if (self.quiet) return;
            const Sent = @TypeOf(event);
            comptime std.debug.assert(@sizeOf(Sent) <= worlds.event_bytes);

            var stored: worlds.Event = .{
                .data = @splat(0),
                .kind = indexOf(game.events, Sent),
                .to_kind = indexOf(game.entities, T),
                .slot = to.slot,
                .version = to.version,
            };
            @memcpy(stored.data[0..@sizeOf(Sent)], std.mem.asBytes(&event));
            self.world.events.push(stored);
        }

        pub fn spawn(self: *Self, value: anytype) void {
            if (self.quiet) return;
            if (self.world.pool(@TypeOf(value)).spawn(value) == null) self.shared.dropped += 1;
        }

        pub fn remove(self: *Self) void {
            self.removed = true;
        }

        /// The places that the map marks, going round.
        pub fn place(self: *const Self, number: f32) math.V3 {
            const which: usize = @intFromFloat(@max(0, number));
            const places = self.shared.places[0..self.shared.place_count];
            if (places.len > 0) return places[which % places.len].position;
            if (game.places.len == 0) return .{ 0, 2, 0 };
            return game.places[which % game.places.len];
        }

        pub fn camera(self: *Self, position: math.V3, yaw: f32, pitch: f32) void {
            self.shared.camera = .{ .position = position, .yaw = yaw, .pitch = pitch };
        }

        /// How many characters were loaded. With none, the game draws something simpler.
        pub fn characters(self: *const Self) f32 {
            return @floatFromInt(self.shared.model_count);
        }

        pub fn character(
            self: *Self,
            model: f32,
            feet: math.V3,
            yaw: f32,
            pitch: f32,
            velocity: math.V3,
            grounded: bool,
            bent: f32,
            lying: f32,
        ) void {
            const shared = self.shared;
            if (shared.model_count == 0 or shared.body_count == bridge.max_bodies) return;
            shared.bodies[shared.body_count] = .{
                .feet = feet,
                .yaw = yaw,
                .velocity = velocity,
                .pitch = pitch,
                .key = self.key,
                .model = @as(u32, @intFromFloat(@max(0, model))) % shared.model_count,
                .grounded = grounded,
                .bent = math.clamp(bent, 0, 1),
                .lying = math.clamp(lying, 0, 1),
            };
            shared.body_count += 1;
        }

        /// Gives the character drawn last something long to hold.
        pub fn characterHolds(self: *Self, bar: math.V3, right_hand: f32, left_hand: f32) void {
            const shared = self.shared;
            if (shared.body_count == 0) return;
            const body = &shared.bodies[shared.body_count - 1];
            body.holds_bar = true;
            body.bar = bar;
            body.right_hand = right_hand;
            body.left_hand = left_hand;
        }

        pub fn putBlock(self: *Self, position: math.V3, kind: anytype) void {
            // Our own computer only guesses where we walk. Blocks change when the server says so.
            if (self.quiet) return;
            const x, const y, const z = kit.walls.cells.place(position);
            if (kit.walls.cells.holds(x, y, z)) self.shared.change(kit.walls.cells.index(x, y, z), @backingInt(kind));
        }

        pub fn clock(self: *const Self) f32 {
            return self.shared.clock + self.shared.clock_from;
        }

        pub fn sky(self: *Self, yaw: f32, height: f32, dust: f32) void {
            self.shared.sky = .{ yaw, height, math.clamp(dust, 0, 1) };
        }

        pub fn ground(self: *Self, color: math.V3) void {
            self.shared.ground = color;
        }

        pub fn panel(self: *Self, center: math.V2, size: math.V2, color: math.V3) void {
            const shared = self.shared;
            if (shared.panel_count == bridge.max_panels) return;
            shared.panels[shared.panel_count] = .{ .center = center, .size = size, .color = color };
            shared.panel_count += 1;
        }

        pub fn box(self: *Self, center: math.V3, size: math.V3, yaw: f32, color: math.V3) void {
            self.shared.box(center, size, yaw, 0, color);
        }

        pub fn boxAimed(self: *Self, center: math.V3, size: math.V3, yaw: f32, pitch: f32, color: math.V3) void {
            self.shared.box(center, size, yaw, pitch, color);
        }
    };
}

fn Iterator(comptime T: type) type {
    return struct {
        pool: *kit.Pool(T, T.capacity),
        at: usize = 0,

        pub fn next(self: *@This()) ?struct { id: kit.Id(T), it: *const T } {
            while (self.at < T.capacity) {
                const slot = self.at;
                self.at += 1;
                if (self.pool.alive[slot]) return .{ .id = self.pool.idOf(slot), .it = &self.pool.items[slot] };
            }
            return null;
        }
    };
}
