//! Turns a world of blocks into faces for the GPU. Only the part around a change is made again.
const std = @import("std");
const math = @import("shared").math;
const gpu = @import("shared").gpu;
const memory = @import("shared").memory;
const Cells = @import("shared").Cells;
const vk = @import("vk.zig");
const View = @import("view.zig").View;
const Pipelines = @import("pipelines.zig").Pipelines;
const Shared = memory.Shared;
const Face = gpu.Face;
const V3 = math.V3;
const c = vk.c;
const dev = &vk.dev;

/// Blocks in each direction that are made together.
const side = 32;
/// Faces are handed out in pages, so a part can grow without moving the others.
const page_faces = 256;
const max_pages = 8192;
/// Lamps that shine at the same time.
pub const max_lamps = 24;

/// In `Face.look`: no corner is in the shade.
const all_open = 0xff00;
const Page = struct { index: u32, count: u32 };
const Part = struct {
    solid: std.ArrayList(Page) = .empty,
    clear: std.ArrayList(Page) = .empty,
    lamps: std.ArrayList([3]f32) = .empty,
    dirty: bool = true,
};

pub const Land = struct {
    gpa: std.mem.Allocator,
    faces: vk.Buffer(Face),
    /// Every block, for light to travel through. The GPU reads it while single bytes change, which is harmless.
    cells: vk.Buffer(u8),
    kinds: vk.Buffer(gpu.Kind),
    parts: []Part,
    counts: [3]u32,
    free_pages: std.ArrayList(u32) = .empty,
    /// Pages the GPU may still be reading, and the frame after which it cannot.
    resting: std.ArrayList(struct { page: u32, until: u64 }) = .empty,
    /// Faces for the water beyond the edge of the world.
    sea: ?u32 = null,
    version: u32 = 0,
    seen: u32 = 0,
    /// The frame in which something last changed.
    changed: u64 = 0,

    pub fn init(gpa: std.mem.Allocator, g: *vk.Gpu, s: *Shared) !Land {
        const world: Cells = .of(s);
        const counts = [3]u32{ s.grid[0] / side, s.grid[1] / side, s.grid[2] / side };
        var l: Land = .{
            .gpa = gpa,
            .faces = try g.buffer(Face, max_pages * page_faces, false),
            .cells = try g.buffer(u8, world.total(), false),
            .kinds = try g.buffer(gpu.Kind, memory.max_kinds, false),
            .counts = counts,
            .parts = try gpa.alloc(Part, counts[0] * counts[1] * counts[2]),
        };
        for (l.parts) |*p| p.* = .{};
        try l.free_pages.ensureTotalCapacity(gpa, max_pages);
        for (0..max_pages) |i| l.free_pages.appendAssumeCapacity(@intCast(max_pages - 1 - i));
        return l;
    }
    pub fn free(l: *Land, g: *vk.Gpu) void {
        inline for (.{ l.faces, l.cells, l.kinds }) |b| g.freeBuffer(b);
        for (l.parts) |*p| {
            p.solid.deinit(l.gpa);
            p.clear.deinit(l.gpa);
            p.lamps.deinit(l.gpa);
        }
        l.gpa.free(l.parts);
        l.free_pages.deinit(l.gpa);
        l.resting.deinit(l.gpa);
    }

    /// Follows what the game did. `frame` counts pictures.
    pub fn update(l: *Land, s: *Shared, frame: u64) !void {
        const world: Cells = .of(s);
        @memcpy(l.kinds.items, &s.kinds);
        const count = @atomicLoad(u32, &s.change_count, .acquire);
        if (l.version != s.grid_version or count < l.seen) {
            l.version = s.grid_version;
            @memcpy(l.cells.items[0..world.total()], s.cells[0..world.total()]);
            for (l.parts) |*p| p.dirty = true;
            l.changed = frame;
            try l.makeSea(world);
        } else for (s.changes[l.seen..count]) |x| {
            l.cells.items[x.cell] = x.now;
            const y: i32 = @intCast(x.cell % s.grid[1]);
            const rest = x.cell / s.grid[1];
            // Faces and shaded corners of the neighbours change too.
            for ([_]i32{ -1, 1 }) |dx| for ([_]i32{ -1, 1 }) |dy| for ([_]i32{ -1, 1 }) |dz| {
                const at = [3]i32{ @as(i32, @intCast(rest % s.grid[0])) + dx, y + dy, @as(i32, @intCast(rest / s.grid[0])) + dz };
                if (world.holds(at[0], at[1], at[2])) l.parts[l.partOf(at)].dirty = true;
            };
            l.changed = frame;
        }
        l.seen = count;
        var i: usize = 0;
        while (i < l.resting.items.len) {
            if (l.resting.items[i].until < frame) l.free_pages.appendAssumeCapacity(l.resting.swapRemove(i).page) else i += 1;
        }
        for (l.parts, 0..) |*p, n| if (p.dirty) {
            p.dirty = false;
            for ([_]*std.ArrayList(Page){ &p.solid, &p.clear }) |list| {
                for (list.items) |old| try l.resting.append(l.gpa, .{ .page = old.index, .until = frame + 3 });
                list.clearRetainingCapacity();
            }
            p.lamps.clearRetainingCapacity();
            try l.make(world, p, l.cornerOf(n));
        };
    }
    /// If there is water at the corner of the world, it goes on forever.
    fn makeSea(l: *Land, world: Cells) !void {
        if (l.sea) |old| try l.resting.append(l.gpa, .{ .page = old, .until = 0 });
        l.sea = null;
        var y = world.size[1];
        while (y > 0) {
            y -= 1;
            const k = world.get(0, y, 0);
            if (k == 0) continue;
            if (world.kinds[k].surface != .water) return;
            l.sea = l.free_pages.pop() orelse return;
            // Four large pieces around the world.
            for (0..4) |i| {
                l.faces.items[@as(usize, l.sea.?) * page_faces + i] = .{
                    .place = @as(u32, @intCast(i)) | @as(u32, @intCast(y)) << 8 | Face.sea << 24,
                    .look = @as(u32, k) | all_open,
                };
            }
            return;
        }
    }
    fn partOf(l: *const Land, at: [3]i32) usize {
        const p = [3]usize{ @intCast(@divTrunc(at[0], side)), @intCast(@divTrunc(at[1], side)), @intCast(@divTrunc(at[2], side)) };
        return p[0] + l.counts[0] * (p[1] + l.counts[1] * p[2]);
    }
    fn cornerOf(l: *const Land, n: usize) [3]i32 {
        return .{ @intCast(n % l.counts[0] * side), @intCast(n / l.counts[0] % l.counts[1] * side), @intCast(n / l.counts[0] / l.counts[1] * side) };
    }

    fn make(l: *Land, world: Cells, part: *Part, from: [3]i32) !void {
        var z = from[2];
        while (z < from[2] + side) : (z += 1) {
            var x = from[0];
            while (x < from[0] + side) : (x += 1) {
                var y = from[1];
                while (y < from[1] + side) : (y += 1) {
                    const k = world.at[world.index(x, y, z)];
                    if (k == 0) continue;
                    const clear = world.kinds[k].clear();
                    if (world.kinds[k].glow > 0) try part.lamps.append(l.gpa, world.corner() + V3{
                        @as(f32, @floatFromInt(x)) + 0.5,
                        @as(f32, @floatFromInt(y)) + 0.5,
                        @as(f32, @floatFromInt(z)) + 0.5,
                    });
                    for (0..6) |d| {
                        const axis = d / 2;
                        const way: i32 = if (d % 2 == 0) 1 else -1;
                        var front = [3]i32{ x, y, z };
                        front[axis] += way;
                        if (!world.holds(front[0], front[1], front[2]) and front[1] < world.size[1]) continue;
                        const n = world.get(front[0], front[1], front[2]);
                        if (n != 0 and (n == k or !world.kinds[n].clear())) continue;
                        const look = if (clear and world.kinds[k].glow == 0) @as(u32, k) | all_open else shade(world, .{ x, y, z }, front, axis) | k;
                        // A lamp is glass that shines, and is drawn like a solid block.
                        try l.add(if (clear and world.kinds[k].glow == 0) &part.clear else &part.solid, .{
                            .place = @as(u32, @intCast(x)) | @as(u32, @intCast(y)) << 8 | @as(u32, @intCast(z)) << 16 | @as(u32, @intCast(d)) << 24,
                            .look = look,
                        });
                    }
                }
            }
        }
    }
    /// How much of the sky each corner sees past its neighbours, and which edges stick out.
    fn shade(world: Cells, at: [3]i32, front: [3]i32, axis: usize) u32 {
        const u = (axis + 1) % 3;
        const v = (axis + 2) % 3;
        const full = struct {
            fn full(cells: Cells, p: [3]i32, a: usize, da: i32, b: usize, db: i32) bool {
                var q = p;
                q[a] += da;
                q[b] += db;
                const k = cells.get(q[0], q[1], q[2]);
                return k != 0 and !cells.kinds[k].clear();
            }
        }.full;
        var out: u32 = 0;
        for (0..4) |i| {
            const du: i32 = if (i & 1 == 1) 1 else -1;
            const dv: i32 = if (i & 2 == 2) 1 else -1;
            const a = full(world, front, u, du, v, 0);
            const b = full(world, front, u, 0, v, dv);
            const open: u32 = if (a and b) 0 else 3 - @as(u32, @intFromBool(a)) - @intFromBool(b) - @intFromBool(full(world, front, u, du, v, dv));
            out |= open << @intCast(8 + 2 * i);
        }
        for ([_]struct { usize, i32 }{ .{ u, -1 }, .{ u, 1 }, .{ v, -1 }, .{ v, 1 } }, 0..) |e, i| {
            if (!full(world, at, e[0], e[1], v, 0) and !full(world, front, e[0], e[1], v, 0)) out |= @as(u32, 1) << @intCast(16 + i);
        }
        return out;
    }
    fn add(l: *Land, list: *std.ArrayList(Page), f: Face) !void {
        if (list.items.len == 0 or list.items[list.items.len - 1].count == page_faces) {
            const page = l.free_pages.pop() orelse return;
            try list.append(l.gpa, .{ .index = page, .count = 0 });
        }
        const last = &list.items[list.items.len - 1];
        l.faces.items[@as(usize, last.index) * page_faces + last.count] = f;
        last.count += 1;
    }

    /// The lamps nearest to the eye.
    pub fn nearLamps(l: *const Land, eye: V3, out: *[max_lamps]gpu.Lamp) u32 {
        var n: u32 = 0;
        var far: [max_lamps]f32 = undefined;
        for (l.parts) |p| for (p.lamps.items) |lamp| {
            const d = math.length(@as(V3, lamp) - eye);
            if (d > 70) continue;
            var i: usize = n;
            if (n == max_lamps) {
                if (d >= far[max_lamps - 1]) continue;
                i = max_lamps - 1;
            } else n += 1;
            while (i > 0 and far[i - 1] > d) : (i -= 1) {
                far[i] = far[i - 1];
                out[i] = out[i - 1];
            }
            far[i] = d;
            out[i] = .{ .position = lamp, .reach = 9 };
        };
        return n;
    }

    /// Tells the shaders where it is.
    pub fn describe(l: *const Land, frame: *gpu.Frame) void {
        frame.cells = l.cells.address.as(u32);
        frame.kinds = l.kinds.address;
        frame.faces = l.faces.address;
    }
    /// Draws every page that can be seen, near ones first, but what is see-through from far to near.
    pub fn draw(l: *const Land, cmd: c.VkCommandBuffer, pipelines: *const Pipelines, frame: *const gpu.Frame, which: enum { shadow, solid, clear }) void {
        vk.use(cmd, switch (which) {
            .shadow => pipelines.land_shadow,
            .solid => pipelines.land,
            .clear => pipelines.land_clear,
        });
        const view: View = .{ .frame = frame, .shadow = which == .shadow };
        const clear = which == .clear;
        const Near = struct {
            far: f32,
            part: u16,
            fn before(_: void, a: @This(), b: @This()) bool {
                return a.far < b.far;
            }
        };
        var order: [512]Near = undefined;
        var n: usize = 0;
        const half: V3 = @splat(side * 0.5);
        const corner = V3{ @as(f32, @floatFromInt(frame.size[0])) * -0.5, 0, @as(f32, @floatFromInt(frame.size[2])) * -0.5 };
        for (l.parts, 0..) |p, i| {
            const list = if (clear) p.clear else p.solid;
            if (list.items.len == 0 or n == order.len) continue;
            const at = l.cornerOf(i);
            const middle = V3{ @floatFromInt(at[0]), @floatFromInt(at[1]), @floatFromInt(at[2]) } + half + corner;
            const far = view.sees(middle, math.length(half)) orelse continue;
            order[n] = .{ .far = if (clear) -far else far, .part = @intCast(i) };
            n += 1;
        }
        if (clear) if (l.sea) |page| drawFaces(cmd, page, 4);
        std.sort.pdq(Near, order[0..n], {}, Near.before);
        for (order[0..n]) |o| {
            const p = &l.parts[o.part];
            for ((if (clear) p.clear else p.solid).items) |page| drawFaces(cmd, page.index, page.count);
        }
    }
    /// Six corners for each face.
    fn drawFaces(cmd: c.VkCommandBuffer, page: u32, count: u32) void {
        dev.CmdDraw(cmd, count * 6, 1, page * page_faces * 6, 0);
    }
};
