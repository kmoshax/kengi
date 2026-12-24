//! Everyone in the picture: the models on the GPU, and where each body is right now.
const std = @import("std");
const math = @import("math");
const gpu = @import("shaders");
const memory = @import("bridge");
const vk = @import("vulkan");
const Body = @import("characters").Body;
const Model = @import("characters").Model;
const Texture = @import("images").Texture;
const Bindings = @import("bindings.zig").Bindings;
const Pipelines = @import("pipelines.zig").Pipelines;
const Which = @import("pipelines.zig").Which;
const DrawBody = memory.DrawBody;
const V3 = math.V3;
const c = vk.c;
const dev = &vk.dev;

/// For the bones and faces of everyone in one picture.
pub const bytes = 12 * 1024 * 1024;
/// Faces only move this near, in metres. Further away nobody can tell.
const face_reach = 14;

/// A character model on the GPU. Its pictures start at `picture` in the list of all pictures.
const Doll = struct {
    model: *const Model,
    vertices: vk.Buffer(gpu.Vertex),
    indices: vk.Buffer(u32),
    toons: vk.Buffer(gpu.Toon),
    picture: u32,
    /// Whether anything on it is see-through, or has an outline.
    clear: bool,
    outlined: bool,
};

pub const People = struct {
    gpa: std.mem.Allocator,
    dolls: []Doll = &.{},
    /// Everyone who was drawn lately, by key.
    bodies: std.AutoHashMapUnmanaged(u64, *Body) = .empty,
    /// Who to draw now.
    shown: [memory.max_bodies]struct { doll: *const Doll, at: gpu.At(gpu.Cast) } = undefined,
    shown_count: usize = 0,

    /// The models must live as long as this does.
    pub fn init(gpa: std.mem.Allocator, g: *vk.Gpu, bindings: *Bindings, models: []const Model) !People {
        const dolls = try gpa.alloc(Doll, models.len);
        for (models, dolls) |*m, *d| {
            d.* = .{
                .model = m,
                .vertices = try g.upload(gpu.Vertex, m.parts.vertices),
                .indices = try g.upload(u32, m.parts.indices),
                .toons = try g.upload(gpu.Toon, m.parts.materials),
                .picture = @intCast(bindings.pictures.items.len),
                .clear = false,
                .outlined = false,
            };
            for (m.parts.materials) |t| {
                d.clear = d.clear or t.clear();
                d.outlined = d.outlined or t.outlined();
            }
            for (m.parts.textures) |texture| try addTexture(gpa, g, bindings, texture);
        }
        return .{ .gpa = gpa, .dolls = dolls };
    }

    pub fn free(self: *People, g: *vk.Gpu) void {
        for (self.dolls) |x| inline for (.{ x.vertices, x.indices, x.toons }) |b| g.freeBuffer(b);
        self.gpa.free(self.dolls);
        var each = self.bodies.valueIterator();
        while (each.next()) |b| {
            b.*.free(self.gpa);
            self.gpa.destroy(b.*);
        }
        self.bodies.deinit(self.gpa);
    }

    /// Moves everyone and writes their bones for the GPU. `to` belongs to this picture, and `count` is its numbep.
    pub fn animate(self: *People, to: vk.Buffer(u8), looks: []const DrawBody, eye: V3, dt: f32, count: u64) !void {
        self.shown_count = 0;
        if (self.dolls.len == 0) return;
        var used: usize = 0;
        for (looks) |x| {
            if (x.model >= self.dolls.len) continue;
            const doll = &self.dolls[x.model];
            const m = doll.model;
            const found = try self.bodies.getOrPut(self.gpa, @as(u64, x.model) << 32 | x.key);
            if (!found.found_existing) {
                errdefer _ = self.bodies.remove(@as(u64, x.model) << 32 | x.key);
                const new = try self.gpa.create(Body);
                errdefer self.gpa.destroy(new);
                new.* = try .init(self.gpa, m);
                found.value_ptr.* = new;
            }
            const b = found.value_ptr.*;
            b.last_used = count;
            b.step(x, eye, dt);
            const soft: usize = if (math.length(@as(V3, x.feet) - eye) < face_reach) m.soft_count else 0;
            // Up close every character has materials of its own, because expressions may change them.
            const toons: usize = if (soft > 0) m.parts.materials.len else 0;
            const toons_at = used + @sizeOf(gpu.Cast);
            const joints_at = std.mem.alignForward(usize, toons_at + toons * @sizeOf(gpu.Toon), 16);
            const soft_at = joints_at + m.parts.joints.len * @sizeOf(gpu.Bone);
            const end = std.mem.alignForward(usize, soft_at + soft * @sizeOf(gpu.Soft), 16);
            if (end > to.items.len) break;
            b.writeJoints(part(gpu.Bone, to, joints_at, m.parts.joints.len));
            if (toons > 0) b.face.writeMaterials(b, part(gpu.Toon, to, toons_at, toons));
            if (soft > 0) b.face.writePoints(b, part(gpu.Soft, to, soft_at, soft));
            part(gpu.Cast, to, used, 1)[0] = .{
                .vertices = doll.vertices.address,
                .toons = if (toons > 0) to.address.plus(toons_at).as(gpu.Toon) else doll.toons.address,
                .joints = to.address.plus(joints_at).as(gpu.Bone),
                .soft = to.address.plus(soft_at).as(gpu.Soft),
                .soft_first = m.first_soft,
                .soft_count = @intCast(soft),
                .picture = doll.picture,
            };
            self.shown[self.shown_count] = .{ .doll = doll, .at = to.address.plus(used).as(gpu.Cast) };
            self.shown_count += 1;
            used = end;
        }
        if (count % 256 == 0) self.forget(count);
    }

    /// Forgets those nobody has drawn for some seconds.
    fn forget(self: *People, count: u64) void {
        var gone: [64]u64 = undefined;
        var n: usize = 0;
        var each = self.bodies.iterator();
        while (each.next()) |e| if (e.value_ptr.*.last_used + 600 < count and n < gone.len) {
            gone[n] = e.key_ptr.*;
            n += 1;
        };
        for (gone[0..n]) |k| {
            const b = self.bodies.fetchRemove(k).?.value;
            b.free(self.gpa);
            self.gpa.destroy(b);
        }
    }

    pub fn draw(p: *const People, cmd: c.VkCommandBuffer, bindings: *const Bindings, pipelines: *const Pipelines, frame: gpu.At(gpu.Frame), which: Which) void {
        if (p.shown_count == 0) return;
        vk.use(cmd, switch (which) {
            .shadow => pipelines.doll_shadow,
            .solid => pipelines.doll,
            .line => pipelines.doll_line,
            .clear => pipelines.doll_clear,
        });
        for (p.shown[0..p.shown_count]) |s| {
            const d = s.doll;
            if ((which == .clear and !d.clear) or (which == .line and !d.outlined)) continue;
            dev.CmdBindIndexBuffer(cmd, d.indices.handle, 0, c.VK_INDEX_TYPE_UINT32);
            for (d.model.parts.pieces) |x| {
                const toon = d.model.parts.materials[x.material];
                // Parts made only for looking out of the character's own eyes.
                if (x.seen_by == .self) continue;
                switch (which) {
                    .shadow, .solid => if (toon.clear()) continue,
                    .line => if (!toon.outlined()) continue,
                    .clear => if (!toon.clear()) continue,
                }
                const both = toon.mode.both_sides or which == .shadow;
                dev.CmdSetCullMode(cmd, if (which == .line) c.VK_CULL_MODE_FRONT_BIT else if (both) c.VK_CULL_MODE_NONE else c.VK_CULL_MODE_BACK_BIT);
                bindings.push(cmd, .{ .frame = frame, .cast = s.at, .first_joint = x.first_joint, .toon_index = x.material });
                dev.CmdDrawIndexed(cmd, x.count, 1, x.first, 0, 0);
            }
        }
    }
};

fn addTexture(gpa: std.mem.Allocator, g: *vk.Gpu, bindings: *Bindings, texture: Texture) !void {
    try bindings.addPicture(gpa, g, .{
        .width = texture.width,
        .height = texture.height,
        .levels = texture.levels,
        .format = switch (texture.holds) {
            .colors => .packed_colors,
            .numbers => .packed_numbers,
        },
        .bytes = texture.bytes,
    });
}

/// `count` items that start `at` bytes into the buffer.
fn part(comptime T: type, of: vk.Buffer(u8), at: usize, count: usize) []T {
    return @as([*]T, @ptrCast(@alignCast(of.items[at..].ptr)))[0..count];
}
