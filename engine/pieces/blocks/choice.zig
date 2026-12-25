//! Chooses which parts of the land are drawn: whole blocks near the eye, and with each doubling of the distance columns twice as wide,
//! as in the mod Distant Horizons (2020).
//! A part gives way to the four that lie in it only when all of them are there, so there is always something to see.
const std = @import("std");
const math = @import("math");
const blocks = @import("blocks");
const hot = @import("hot");
const Key = blocks.Key;
pub const Node = @import("node.zig").Node;
pub const Range = @import("node.zig").Range;
const V3 = math.V3;
const Allocator = std.mem.Allocator;

/// Whoever stands at a border does not make parts come and go all the time.
const stays_split = 1.1;

pub const Nodes = std.AutoHashMapUnmanaged(Key, *Node);

/// What is not there at all comes before what is only old, and then the smaller the urgency, the sooner.
pub const Wish = struct {
    node: *Node,
    urgency: f32,

    pub fn comesFirst(_: void, a: Wish, b: Wish) bool {
        const a_is_new = a.node.made == null;
        const b_is_new = b.node.made == null;
        return if (a_is_new == b_is_new) a.urgency < b.urgency else a_is_new;
    }
};

pub const Choice = struct {
    nodes: *Nodes,
    eye: V3,
    height: f32,
    /// So many metres from the eye blocks are whole.
    reach: f32,
    /// Which land it is, how many changes were made in it, and which picture.
    version: u32,
    changes: u32,
    count: u64,
    /// In seconds.
    now: f32,

    /// What is drawn, and what should be made for it.
    chosen: *std.ArrayList(*Node),
    wishes: *std.ArrayList(Wish),

    pub const make = hot.function("Choice.make", makeNow);

    fn makeNow(self: *Choice, gpa: Allocator) Allocator.Error!void {
        for (self.chosen.items) |node| node.is_chosen = false;
        self.chosen.clearRetainingCapacity();
        self.wishes.clearRetainingCapacity();

        const top = blocks.levels - 1;
        const furthest: i32 = @intFromFloat(self.reachOf(top));
        const x: i32 = @intFromFloat(self.eye[0]);
        const z: i32 = @intFromFloat(self.eye[2]);
        const first: Key = .at(top, x - furthest, z - furthest);
        const last: Key = .at(top, x + furthest, z + furthest);
        for (0..@intCast(last.z - first.z + 1)) |south| for (0..@intCast(last.x - first.x + 1)) |east| {
            const key = first.beside(@intCast(east), @intCast(south));
            if (self.distanceTo(key) < self.reachOf(top)) _ = try self.cover(gpa, key);
        };

        for (self.chosen.items) |node| node.is_chosen = true;
        std.mem.sortUnstable(Wish, self.wishes.items, {}, Wish.comesFirst);
    }

    /// Whether everything in this part can be seen now.
    fn cover(self: *Choice, gpa: Allocator, key: Key) error{OutOfMemory}!bool {
        const node = try self.nodeOf(gpa, key);
        const was_needed = node.asked + 1 == self.count;
        if (!was_needed) node.wished = null;
        node.asked = self.count;
        const distance = self.distanceTo(key);
        const longer: f32 = if (node.is_split) stays_split else 1;
        node.is_split = key.level > 0 and distance < self.reachOf(key.level - 1) * longer;

        if (node.is_split and try self.coverWithFour(gpa, key)) {
            // It is needed as soon as the eye goes away, or comes to where not everything is there yet.
            node.wished = null;
            if (node.made == null) try self.wish(gpa, node, distance);
            return true;
        }
        if (node.isDue(self.version, self.now)) {
            if (node.wished == null) node.wished = self.now;
            try self.wish(gpa, node, distance);
        }
        if (node.made != null) {
            try self.chosen.append(gpa, node);
            return true;
        }
        return !node.is_split and try self.coverWithOld(gpa, key);
    }

    fn coverWithFour(self: *Choice, gpa: Allocator, key: Key) !bool {
        const before = self.chosen.items.len;
        var is_covered = true;
        for (0..4) |number| is_covered = try self.cover(gpa, key.child(@intCast(number))) and is_covered;
        if (!is_covered) self.chosen.shrinkRetainingCapacity(before);
        return is_covered;
    }

    /// With finer parts that are still there from when the eye was nearer.
    fn coverWithOld(self: *Choice, gpa: Allocator, key: Key) error{OutOfMemory}!bool {
        if (key.level == 0) return false;
        const before = self.chosen.items.len;
        for (0..4) |number| {
            const child = key.child(@intCast(number));
            const node = self.nodes.get(child);
            if (node) |known| known.asked = self.count;
            if (node != null and node.?.made != null) {
                try self.chosen.append(gpa, node.?);
            } else if (node == null or !try self.coverWithOld(gpa, child)) {
                self.chosen.shrinkRetainingCapacity(before);
                return false;
            }
        }
        return true;
    }

    fn wish(self: *Choice, gpa: Allocator, node: *Node, distance: f32) !void {
        if (node.is_busy) return;
        const size: f32 = @floatFromInt(node.key.size());
        try self.wishes.append(gpa, .{ .node = node, .urgency = distance / size });
    }

    fn nodeOf(self: *Choice, gpa: Allocator, key: Key) !*Node {
        const entry = try self.nodes.getOrPut(gpa, key);
        if (!entry.found_existing) {
            errdefer _ = self.nodes.remove(key);
            entry.value_ptr.* = try gpa.create(Node);
            entry.value_ptr.*.* = .{ .key = key, .needs = self.changes };
        }
        return entry.value_ptr.*;
    }

    fn reachOf(self: *const Choice, level: u8) f32 {
        return self.reach * @as(f32, @floatFromInt(@as(u32, 1) << @intCast(level)));
    }

    fn distanceTo(self: *const Choice, key: Key) f32 {
        const x, const z = key.corner();
        const size: f32 = @floatFromInt(key.size());
        const low: V3 = .{ @floatFromInt(x), 0, @floatFromInt(z) };
        const high = low + V3{ size, self.height, size };
        return math.length(@max(@max(low - self.eye, self.eye - high), math.splat(0)));
    }
};
