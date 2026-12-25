//! Everyone in the picture: the models on the GPU, and where each body is right now.
const std = @import("std");
const math = @import("math");
const shaders = @import("shaders");
const bridge = @import("bridge");
const vk = @import("vulkan");
const Body = @import("characters").Body;
const Model = @import("characters").Model;
const Bindings = @import("bindings.zig").Bindings;
const Doll = @import("doll.zig").Doll;
const Drawing = @import("pipelines.zig").Drawing;
const Workshop = @import("pipelines.zig").Workshop;
const DrawBody = bridge.DrawBody;
const V3 = math.V3;
const c = vk.c;
const device = vk.device;

/// For the bones and faces of everyone in one picture.
pub const bytes = 12 * 1024 * 1024;
/// Faces only move this near, in metres. Further away nobody can tell.
const face_reach = 14;
/// A body that was not drawn for so many pictures is forgotten.
const patience = 600;

const Pipelines = @import("pipelines.zig").Pipelines("characters", .{
    .shadow = Drawing{ .vertex = "dollShadowVertex", .picks_sides = true, .shadow = true },
    .solid = Drawing{ .vertex = "dollVertex", .pixel = "dollPixel", .picks_sides = true },
    .line = Drawing{ .vertex = "dollLineVertex", .pixel = "dollLinePixel", .picks_sides = true },
    .clear = Drawing{ .vertex = "dollVertex", .pixel = "dollClearPixel", .picks_sides = true, .clear = true },
});
const What = Pipelines.Way;

pub const People = struct {
    gpa: std.mem.Allocator,
    pipelines: Pipelines,
    dolls: []Doll,
    /// Everyone who was drawn lately.
    bodies: std.AutoHashMapUnmanaged(Key, *Body) = .empty,
    /// Who to draw now.
    shown: [bridge.max_bodies]Shown = undefined,
    shown_count: usize = 0,

    const Key = struct { model: u32, key: u32 };
    const Shown = struct { doll: *const Doll, cast: shaders.At(shaders.Cast) };

    /// The models must live as long as this does.
    pub fn init(workshop: *const Workshop, bindings: *Bindings, models: []const Model) !People {
        const gpa = workshop.gpa;
        const dolls = try gpa.alloc(Doll, models.len);
        for (models, dolls) |*model, *doll| doll.* = try .init(gpa, workshop.gpu, bindings, model);
        return .{ .gpa = gpa, .pipelines = try .init(workshop), .dolls = dolls };
    }

    pub fn free(self: *People, gpu: *vk.Gpu) void {
        self.pipelines.free(gpu);
        for (self.dolls) |doll| doll.free(gpu);
        self.gpa.free(self.dolls);
        var each = self.bodies.valueIterator();
        while (each.next()) |body| self.freeBody(body.*);
        self.bodies.deinit(self.gpa);
    }

    fn freeBody(self: *People, body: *Body) void {
        body.free(self.gpa);
        self.gpa.destroy(body);
    }

    /// Moves everyone and writes their bones for the GPU. `to` belongs to this picture, and `count` is its number.
    pub fn animate(self: *People, to: vk.Buffer(u8), looks: []const DrawBody, eye: V3, dt: f32, count: u64) !void {
        self.shown_count = 0;
        var room: Room = .{ .buffer = to };
        for (looks) |look| {
            if (look.model >= self.dolls.len) continue;
            const doll = &self.dolls[look.model];
            const body = try self.bodyOf(.{ .model = look.model, .key = look.key }, doll.model);
            body.last_used = count;
            body.step(look, eye, dt);

            const is_near = math.length(@as(V3, look.feet) - eye) < face_reach;
            const cast = write(&room, doll, body, is_near) orelse break;
            self.shown[self.shown_count] = .{ .doll = doll, .cast = cast };
            self.shown_count += 1;
        }
        if (count % 256 == 0) self.forgetOld(count);
    }

    fn bodyOf(self: *People, key: Key, model: *const Model) !*Body {
        if (self.bodies.get(key)) |known| return known;
        try self.bodies.ensureUnusedCapacity(self.gpa, 1);
        const body = try self.gpa.create(Body);
        errdefer self.gpa.destroy(body);
        body.* = try .init(self.gpa, model);
        self.bodies.putAssumeCapacity(key, body);
        return body;
    }

    /// Nothing when there is no room left.
    fn write(room: *Room, doll: *const Doll, body: *const Body, is_near: bool) ?shaders.At(shaders.Cast) {
        const model = doll.model;
        const has_face = is_near and model.soft_count > 0;
        const cast = room.take(shaders.Cast, 1) orelse return null;
        const joints = room.take(shaders.Bone, model.parts.joints.len) orelse return null;
        const soft = room.take(shaders.Soft, if (has_face) model.soft_count else 0) orelse return null;
        // Up close every character has materials of its own, because expressions may change them.
        const toons = room.take(shaders.Toon, if (has_face) model.parts.materials.len else 0) orelse return null;

        body.writeJoints(joints.items);
        if (has_face) {
            body.face.writeMaterials(body, toons.items);
            body.face.writePoints(body, soft.items);
        }
        cast.items[0] = .{
            .vertices = doll.vertices.address,
            .toons = if (has_face) toons.address else doll.toons.address,
            .joints = joints.address,
            .soft = soft.address,
            .soft_first = model.first_soft,
            .soft_count = @intCast(soft.items.len),
            .picture = doll.picture,
        };
        return cast.address;
    }

    fn forgetOld(self: *People, count: u64) void {
        var old: [64]Key = undefined;
        var old_count: usize = 0;
        var each = self.bodies.iterator();
        while (each.next()) |entry| {
            const is_old = entry.value_ptr.*.last_used + patience < count;
            if (!is_old or old_count == old.len) continue;
            old[old_count] = entry.key_ptr.*;
            old_count += 1;
        }
        for (old[0..old_count]) |key| self.freeBody(self.bodies.fetchRemove(key).?.value);
    }

    pub fn draw(
        self: *const People,
        commands: c.VkCommandBuffer,
        bindings: *const Bindings,
        frame: shaders.At(shaders.Frame),
        what: What,
    ) void {
        if (self.shown_count == 0) return;
        vk.use(commands, self.pipelines.get(what));

        for (self.shown[0..self.shown_count]) |shown| {
            const parts = shown.doll.model.parts;
            device.CmdBindIndexBuffer(commands, shown.doll.indices.handle, 0, c.VK_INDEX_TYPE_UINT32);
            for (parts.pieces) |piece| {
                const toon = parts.materials[piece.material];
                const only_for_own_eyes = piece.seen_by == .self;
                if (only_for_own_eyes or !belongs(toon, what)) continue;

                device.CmdSetCullMode(commands, hiddenSide(toon, what));
                bindings.push(commands, .{
                    .frame = frame,
                    .cast = shown.cast,
                    .first_joint = piece.first_joint,
                    .toon_index = piece.material,
                });
                device.CmdDrawIndexed(commands, piece.count, 1, piece.first, 0, 0);
            }
        }
    }
};

fn belongs(toon: shaders.Toon, what: What) bool {
    return switch (what) {
        .shadow, .solid => !toon.clear(),
        .line => toon.outlined(),
        .clear => toon.clear(),
    };
}

/// An outline is the inside of a slightly larger body.
fn hiddenSide(toon: shaders.Toon, what: What) u32 {
    if (what == .line) return c.VK_CULL_MODE_FRONT_BIT;
    const shows_both = toon.mode.both_sides or what == .shadow;
    return if (shows_both) c.VK_CULL_MODE_NONE else c.VK_CULL_MODE_BACK_BIT;
}

/// Hands out pieces of a buffer, one after the other.
const Room = struct {
    buffer: vk.Buffer(u8),
    used: usize = 0,

    fn List(comptime T: type) type {
        return struct { items: []T, address: shaders.At(T) };
    }

    fn take(self: *Room, comptime T: type, count: usize) ?List(T) {
        const start = std.mem.alignForward(usize, self.used, 16);
        const end = start + count * @sizeOf(T);
        if (end > self.buffer.items.len) return null;
        self.used = end;
        return .{
            .items = @ptrCast(@alignCast(self.buffer.items[start..end])),
            .address = self.buffer.address.plus(start).as(T),
        };
    }
};
