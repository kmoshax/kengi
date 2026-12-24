//! Turns a world of blocks into faces for the GPU. Only the part around a change is made again.
const std = @import("std");
const kit = @import("kit");
const vk = @import("vk.zig");
const V3 = kit.V3;

/// Blocks in each direction that are made together.
const side = 32;
/// Faces are handed out in pages, so a part can grow without moving the others.
const page_faces = 256;
const max_pages = 8192;
pub const max_lamps = 24;

/// One side of one block. Must match `Face` in shaders/frame.slang.
const Face = extern struct {
    /// x, y and z of the block, 8 bits each, then which side.
    place: u32,
    /// The kind, then how open each corner is with 2 bits each, then which edges are round.
    look: u32,
};
const Page = struct { index: u32, count: u32 };
const Part = struct {
    solid: std.ArrayList(Page) = .empty,
    clear: std.ArrayList(Page) = .empty,
    lamps: std.ArrayList([3]f32) = .empty,
    dirty: bool = true,
};

pub const Land = struct {
    gpa: std.mem.Allocator,
    faces: vk.Buffer,
    /// Every block, for light to travel through. The GPU reads it while single bytes change, which is harmless.
    cells: vk.Buffer,
    kinds: vk.Buffer,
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

    pub fn init(gpa: std.mem.Allocator, g: *vk.Gpu, s: *kit.Shared) !Land {
        const c: kit.Cells = .of(s);
        const counts = [3]u32{ s.grid[0] / side, s.grid[1] / side, s.grid[2] / side };
        var l: Land = .{
            .gpa = gpa,
            .faces = try g.buffer(max_pages * page_faces * @sizeOf(Face), false),
            .cells = try g.buffer(c.total(), false),
            .kinds = try g.buffer(@sizeOf(kit.Kind) * kit.max_kinds, false),
            .counts = counts,
            .parts = try gpa.alloc(Part, counts[0] * counts[1] * counts[2]),
        };
        for (l.parts) |*p| p.* = .{};
        try l.free_pages.ensureTotalCapacity(gpa, max_pages);
        for (0..max_pages) |i| l.free_pages.appendAssumeCapacity(@intCast(max_pages - 1 - i));
        return l;
    }
    pub fn deinit(l: *Land, g: *vk.Gpu) void {
        for ([_]vk.Buffer{ l.faces, l.cells, l.kinds }) |b| g.freeBuffer(b);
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
    pub fn update(l: *Land, s: *kit.Shared, frame: u64) !void {
        const c: kit.Cells = .of(s);
        @memcpy(l.kinds.bytes[0..@sizeOf(@TypeOf(s.kinds))], std.mem.asBytes(&s.kinds));
        const count = @atomicLoad(u32, &s.change_count, .acquire);
        if (l.version != s.grid_version or count < l.seen) {
            l.version = s.grid_version;
            @memcpy(l.cells.bytes[0..c.total()], s.cells[0..c.total()]);
            for (l.parts) |*p| p.dirty = true;
            l.changed = frame;
            try l.makeSea(c);
        } else for (s.changes[l.seen..count]) |x| {
            l.cells.bytes[x.cell] = x.now;
            const y: i32 = @intCast(x.cell % s.grid[1]);
            const rest = x.cell / s.grid[1];
            // Faces and shaded corners of the neighbours change too.
            for ([_]i32{ -1, 1 }) |dx| for ([_]i32{ -1, 1 }) |dy| for ([_]i32{ -1, 1 }) |dz| {
                const at = [3]i32{ @as(i32, @intCast(rest % s.grid[0])) + dx, y + dy, @as(i32, @intCast(rest / s.grid[0])) + dz };
                if (c.holds(at[0], at[1], at[2])) l.parts[l.partOf(at)].dirty = true;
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
            try l.make(c, p, l.cornerOf(n));
        };
    }
    /// If there is water at the corner of the world, it goes on forever.
    fn makeSea(l: *Land, c: kit.Cells) !void {
        if (l.sea) |old| try l.resting.append(l.gpa, .{ .page = old, .until = 0 });
        l.sea = null;
        var y = c.size[1];
        while (y > 0) {
            y -= 1;
            const k = c.get(0, y, 0);
            if (k == 0) continue;
            if (c.kinds[k].surface != 18) return;
            l.sea = l.free_pages.pop() orelse return;
            // Four large pieces around the world. Direction 7 tells the shader.
            for (0..4) |i| {
                const f: Face = .{ .place = @as(u32, @intCast(i)) | @as(u32, @intCast(y)) << 8 | 7 << 24, .look = @as(u32, k) | 0xff00 };
                @memcpy(l.faces.bytes[(@as(usize, l.sea.?) * page_faces + i) * @sizeOf(Face) ..][0..@sizeOf(Face)], std.mem.asBytes(&f));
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

    fn make(l: *Land, c: kit.Cells, part: *Part, from: [3]i32) !void {
        var z = from[2];
        while (z < from[2] + side) : (z += 1) {
            var x = from[0];
            while (x < from[0] + side) : (x += 1) {
                var y = from[1];
                while (y < from[1] + side) : (y += 1) {
                    const k = c.at[c.index(x, y, z)];
                    if (k == 0) continue;
                    const clear = c.kinds[k].clear();
                    if (c.kinds[k].glow > 0) try part.lamps.append(l.gpa, c.corner() + V3{
                        @as(f32, @floatFromInt(x)) + 0.5,
                        @as(f32, @floatFromInt(y)) + 0.5,
                        @as(f32, @floatFromInt(z)) + 0.5,
                    });
                    for (0..6) |d| {
                        const axis = d / 2;
                        const way: i32 = if (d % 2 == 0) 1 else -1;
                        var front = [3]i32{ x, y, z };
                        front[axis] += way;
                        if (!c.holds(front[0], front[1], front[2]) and front[1] < c.size[1]) continue;
                        const n = c.get(front[0], front[1], front[2]);
                        if (n != 0 and (n == k or !c.kinds[n].clear())) continue;
                        const look = if (clear and c.kinds[k].glow == 0) @as(u32, k) | 0xff00 else shade(c, .{ x, y, z }, front, axis) | k;
                        // A lamp is glass that shines, and is drawn like a solid block.
                        try l.add(if (clear and c.kinds[k].glow == 0) &part.clear else &part.solid, .{
                            .place = @as(u32, @intCast(x)) | @as(u32, @intCast(y)) << 8 | @as(u32, @intCast(z)) << 16 | @as(u32, @intCast(d)) << 24,
                            .look = look,
                        });
                    }
                }
            }
        }
    }
    /// How much of the sky each corner sees past its neighbours, and which edges stick out.
    fn shade(c: kit.Cells, at: [3]i32, front: [3]i32, axis: usize) u32 {
        const u = (axis + 1) % 3;
        const v = (axis + 2) % 3;
        const full = struct {
            fn full(cells: kit.Cells, p: [3]i32, a: usize, da: i32, b: usize, db: i32) bool {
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
            const a = full(c, front, u, du, v, 0);
            const b = full(c, front, u, 0, v, dv);
            const open: u32 = if (a and b) 0 else 3 - @as(u32, @intFromBool(a)) - @intFromBool(b) - @intFromBool(full(c, front, u, du, v, dv));
            out |= open << @intCast(8 + 2 * i);
        }
        for ([_]struct { usize, i32 }{ .{ u, -1 }, .{ u, 1 }, .{ v, -1 }, .{ v, 1 } }, 0..) |e, i| {
            if (!full(c, at, e[0], e[1], v, 0) and !full(c, front, e[0], e[1], v, 0)) out |= @as(u32, 1) << @intCast(16 + i);
        }
        return out;
    }
    fn add(l: *Land, list: *std.ArrayList(Page), f: Face) !void {
        if (list.items.len == 0 or list.items[list.items.len - 1].count == page_faces) {
            const page = l.free_pages.pop() orelse return;
            try list.append(l.gpa, .{ .index = page, .count = 0 });
        }
        const last = &list.items[list.items.len - 1];
        const at = (@as(usize, last.index) * page_faces + last.count) * @sizeOf(Face);
        @memcpy(l.faces.bytes[at..][0..@sizeOf(Face)], std.mem.asBytes(&f));
        last.count += 1;
    }

    /// The lamps nearest to the eye. Each one is its place and how far it reaches.
    pub fn nearLamps(l: *const Land, eye: V3, out: *[max_lamps][4]f32) u32 {
        var n: u32 = 0;
        var far: [max_lamps]f32 = undefined;
        for (l.parts) |p| for (p.lamps.items) |lamp| {
            const d = kit.length(@as(V3, lamp) - eye);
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
            out[i] = .{ lamp[0], lamp[1], lamp[2], 9 };
        };
        return n;
    }

    /// Runs `draw` for every page that can be seen, near ones first.
    pub fn each(l: *const Land, size: [3]u32, clear: bool, view: anytype, draw: anytype) void {
        var order: [512]struct { far: f32, part: u16 } = undefined;
        var n: usize = 0;
        const half: V3 = @splat(side * 0.5);
        for (l.parts, 0..) |p, i| {
            const list = if (clear) p.clear else p.solid;
            if (list.items.len == 0 or n == order.len) continue;
            const c = l.cornerOf(i);
            const middle = V3{
                @floatFromInt(c[0]),
                @floatFromInt(c[1]),
                @floatFromInt(c[2]),
            } + half - V3{ @as(f32, @floatFromInt(size[0])) * 0.5, 0, @as(f32, @floatFromInt(size[2])) * 0.5 };
            const far = view.sees(middle, kit.length(half)) orelse continue;
            order[n] = .{ .far = if (clear) -far else far, .part = @intCast(i) };
            n += 1;
        }
        if (clear) if (l.sea) |page| draw.page(page * page_faces * 6, 4 * 6);
        std.sort.pdq(@TypeOf(order[0]), order[0..n], {}, struct {
            fn before(_: void, a: @TypeOf(order[0]), b: @TypeOf(order[0])) bool {
                return a.far < b.far;
            }
        }.before);
        for (order[0..n]) |o| {
            const p = &l.parts[o.part];
            for ((if (clear) p.clear else p.solid).items) |page| draw.page(page.index * page_faces * 6, page.count * 6);
        }
    }
};
