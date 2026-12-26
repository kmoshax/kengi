//! What a match remembers of its last seconds, so that whatever goes wrong can be kept as a `Moment`.
const std = @import("std");
const bridge = @import("bridge");
const net = @import("network");
const scene = @import("scene");
const Fault = @import("watch").Fault;
const Watch = @import("watch").Watch;
const Input = @import("input").Input;
const Keys = @import("input").Keys;
const Company = @import("people").Company;
const Stance = @import("people").Stance;
const About = @import("moment.zig").About;
const File = @import("moment.zig").File;
const Look = @import("moment.zig").Look;
const Owner = @import("moment.zig").Owner;
const until_all_are_there = @import("moment.zig").until_all_are_there;
const Options = @import("options.zig").Options;
const fileOf = @import("evidence.zig").fileOf;

/// In ticks. A moment begins so long before the fault, because bodies need a while to get into their stride.
const run_up = 2 * net.rate;
/// From one world that is remembered to the next.
const apart = net.rate / 2;
const world_count = run_up / apart + 2;
const press_count = (world_count + 1) * apart;
/// Pictures can come more often than ticks.
const look_count = press_count * 4;
/// A fault is kept again when it got this much worse.
const much_worse = 1.5;

const World = struct {
    /// After which tick. Nothing was remembered here yet when it is 0.
    tick: u32 = 0,
    layout: u64 = 0,
    change_count: u32 = 0,
    seats: [bridge.max_players]net.Seat = @splat(.free),
    size: usize = 0,
    numbers: [bridge.rows.max_numbers]i64 = undefined,
    memory_size: usize = 0,
    memory: [bridge.max_memory]u8 = undefined,
    asked_keys: Keys = .{},
    /// From a little later.
    has_bodies: bool = false,
    bodies: std.ArrayList(struct { owner: Owner, stance: Stance }) = .empty,
};

const Kept = struct { what: []const u8, worst: f32, file: []u8 };

pub const Past = struct {
    gpa: std.mem.Allocator,
    worlds: [world_count]World = @splat(.{}),
    presses: [press_count][bridge.max_players]Input = undefined,
    looks: [look_count]Look = @splat(.{ .tick = 0, .picture = 0, .showing = 0 }),
    /// How many there were so far.
    looked: usize = 0,
    kept: std.ArrayList(Kept) = .empty,

    pub fn create(gpa: std.mem.Allocator) !*Past {
        const self = try gpa.create(Past);
        self.* = .{ .gpa = gpa };
        return self;
    }

    pub fn destroy(self: *Past) void {
        for (self.kept.items) |kept| self.gpa.free(kept.file);
        for (&self.worlds) |*world| world.bodies.deinit(self.gpa);
        self.kept.deinit(self.gpa);
        self.gpa.destroy(self);
    }

    /// After every tick.
    pub fn remember(self: *Past, server: *const net.Server) void {
        const shared = server.host.shared;
        const tick = server.tick_count;
        self.presses[tick % press_count] = shared.inputs;
        if (tick % apart != 0) return;

        const world = &self.worlds[tick / apart % world_count];
        world.tick = tick;
        world.layout = shared.layout;
        world.change_count = shared.ledger.change_count;
        world.size = shared.kept_count;
        @memcpy(world.numbers[0..world.size], shared.kept[0..world.size]);
        world.memory_size = shared.memory_len;
        @memcpy(world.memory[0..world.memory_size], shared.memory[0..world.memory_size]);
        world.asked_keys = shared.asked_keys;
        for (&world.seats, 0..) |*seat, slot| seat.* = server.seatOf(slot);
        world.has_bodies = false;
        world.bodies.clearRetainingCapacity();
    }

    /// After every picture.
    pub fn rememberLook(self: *Past, look: Look) void {
        self.looks[self.looked % look_count] = look;
        self.looked += 1;
    }

    /// After every picture. Each world gets the bodies that were seen a little later.
    pub fn rememberBodies(self: *Past, tick: u32, company: *const Company) !void {
        for (&self.worlds) |*world| {
            const is_due = world.tick > 0 and !world.has_bodies and tick >= world.tick + until_all_are_there;
            if (!is_due) continue;
            world.has_bodies = true;
            var bodies = company.bodies.iterator();
            while (bodies.next()) |entry| {
                const body = entry.value_ptr.*;
                if (body.last_used != company.count or body.limp != null) continue;
                const key = entry.key_ptr;
                try world.bodies.append(self.gpa, .{ .owner = .{ .model = key.model, .key = key.key }, .stance = body.stance() });
            }
        }
    }

    /// Keeps the moment of everything that has just gone wrong, or worse than before.
    pub fn keepFaults(self: *Past, watch: *Watch, server: *const net.Server, options: *const Options) !void {
        for (watch.faults()) |*fault| {
            const happened_now = fault.times > 0 and fault.second == watch.second;
            if (!happened_now) continue;
            const known = self.keptOf(fault.what);
            if (known) |kept| if (fault.worst <= kept.worst * much_worse) continue;

            const file = try self.fileFor(fault, server, options) orelse continue;
            const kept = known orelse try self.kept.addOne(self.gpa);
            if (known != null) self.gpa.free(kept.file);
            kept.* = .{ .what = fault.what, .worst = fault.worst, .file = file };
        }
    }

    pub fn save(self: *const Past, io: std.Io, folder: []const u8) !void {
        for (self.kept.items) |kept| {
            var name: [512]u8 = undefined;
            try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = try fileOf(&name, folder, kept.what, "kengi"), .data = kept.file });
        }
    }

    fn keptOf(self: *Past, what: []const u8) ?*Kept {
        for (self.kept.items) |*kept| if (std.mem.eql(u8, kept.what, what)) return kept;
        return null;
    }

    /// Nothing when the match has only just begun. The same check shows it again as quickly.
    fn fileFor(self: *const Past, fault: *const Fault, server: *const net.Server, options: *const Options) !?[]u8 {
        const shared = server.host.shared;
        const world = self.worldBefore(server.tick_count -| run_up, shared.layout) orelse return null;
        if (server.tick_count <= world.tick + until_all_are_there) return null;

        var making: scene.Making(File) = .{ .gpa = self.gpa };
        defer making.deinit();
        var about: About = .{
            .what = @splat(0),
            .worst = fault.worst,
            .limit = fault.limit,
            .who = fault.who,
            .begins = world.tick,
            .seen = server.tick_count,
            .seats = world.seats,
            .asked_keys = world.asked_keys,
            .sum = sumOf(shared),
            .level = shared.level,
            .delay = options.delay,
        };
        const length = @min(fault.what.len, about.what.len - 1);
        @memcpy(about.what[0..length], fault.what[0..length]);
        _ = try making.add(.about, about);
        for (shared.fields[0..shared.field_count]) |field| _ = try making.add(.fields, field);
        for (world.numbers[0..world.size]) |number| _ = try making.add(.world, number);
        for (world.memory[0..world.memory_size]) |byte| _ = try making.add(.memory, byte);
        for (shared.ledger.changes[0..world.change_count]) |change| _ = try making.add(.changes, @bitCast(change));
        for (world.tick + 1..server.tick_count + 1) |tick| {
            for (self.presses[tick % press_count], 0..) |input, slot| {
                if (server.seatOf(slot) == .person) _ = try making.add(.presses, .{ .tick = @intCast(tick), .slot = @intCast(slot), .input = input });
            }
        }

        for (self.looks) |look| if (look.tick > world.tick) {
            _ = try making.add(.looks, look);
        };
        for (scene.members.membersOf(Stance)) |member| _ = try making.add(.members, member);
        for (world.bodies.items) |*body| {
            _ = try making.add(.owners, body.owner);
            for (std.mem.asBytes(&body.stance)) |byte| _ = try making.add(.stances, byte);
        }

        var out: std.Io.Writer.Allocating = .init(self.gpa);
        errdefer out.deinit();
        try making.write(&out.writer);
        return try out.toOwnedSlice();
    }

    /// The newest that is old enough, or the oldest of all.
    fn worldBefore(self: *const Past, tick: u32, layout: u64) ?*const World {
        var best: ?*const World = null;
        for (&self.worlds) |*world| {
            if (world.tick == 0 or world.layout != layout) continue;
            const other = best orelse {
                best = world;
                continue;
            };
            const is_better = if (world.tick <= tick) world.tick > other.tick or other.tick > tick else world.tick < other.tick;
            if (is_better) best = world;
        }
        return best;
    }
};

/// Two worlds with the same sum are the same.
pub fn sumOf(shared: *const bridge.Shared) u64 {
    return std.hash.Wyhash.hash(0, std.mem.sliceAsBytes(shared.kept[0..shared.kept_count]));
}
