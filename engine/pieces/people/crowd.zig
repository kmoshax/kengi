const std = @import("std");
const math = @import("math");
const shaders = @import("shaders");
const vk = @import("vulkan");
const drawing = @import("drawing");
const Body = @import("people").Body;
const Model = @import("people").Model;
const Pile = @import("people").Pile;
const layout = @import("people").layout;
const Doll = @import("doll.zig").Doll;
const Bindings = drawing.Bindings;
const Room = drawing.Room;
const DrawBody = @import("people").DrawBody;
const max_bodies = @import("people").max_bodies;
const V3 = math.V3;
const c = vk.c;
const device = vk.device;

/// Faces only move this near, in metres. Further away nobody can tell.
const face_reach = 14;
/// A body that was not drawn for so many pictures is forgotten.
const patience = 600;

/// What of a body is drawn at once.
const What = enum { shadow, solid, line, clear };

/// Everyone in the picture: the models on the GPU, and where each body is right now.
pub const Crowd = struct {
    gpa: std.mem.Allocator,
    dolls: []Doll,
    /// Everyone who was drawn lately.
    bodies: std.AutoHashMapUnmanaged(Key, *Body) = .empty,
    pile: *Pile,
    /// Whose models to draw now.
    shown: [max_bodies]*const Doll = undefined,
    shown_count: usize = 0,

    const Key = struct { model: u32, key: u32 };

    /// The models must live as long as this does.
    pub fn init(gpa: std.mem.Allocator, gpu: *vk.Gpu, bindings: *Bindings, models: []const Model) !Crowd {
        const pile: *Pile = try .create(gpa);
        errdefer gpa.destroy(pile);
        const dolls = try gpa.alloc(Doll, models.len);
        for (models, dolls) |*model, *doll| doll.* = try .init(gpa, gpu, bindings, model);
        return .{ .gpa = gpa, .dolls = dolls, .pile = pile };
    }

    pub fn free(self: *Crowd, gpu: *vk.Gpu) void {
        for (self.dolls) |doll| doll.free(gpu);
        self.gpa.free(self.dolls);
        var each = self.bodies.valueIterator();
        while (each.next()) |body| self.freeBody(body.*);
        self.bodies.deinit(self.gpa);
        self.gpa.destroy(self.pile);
    }

    fn freeBody(self: *Crowd, body: *Body) void {
        body.free(self.gpa);
        self.gpa.destroy(body);
    }

    /// Moves everyone and writes their bones for the GPU. Gives one `Cast` for each who is shown.
    pub fn animate(self: *Crowd, shot: *const drawing.Shot, looks: []const DrawBody) !shaders.At(layout.Cast) {
        const eye = shot.frame.eye;
        const casts = shot.room.take(layout.Cast, looks.len) orelse return error.NoRoom;
        self.shown_count = 0;
        self.leaveUnseen(shot.count);
        self.pile.notice(shot.shared.movingThings());
        self.pile.step(shot.shared.walls(), shot.dt);
        for (looks) |look| {
            if (look.model >= self.dolls.len) continue;
            const doll = &self.dolls[look.model];
            const body = try self.bodyOf(.{ .model = look.model, .key = look.key }, doll.model);
            body.last_used = shot.count;
            body.step(look, eye, shot.shared.walls(), self.pile, shot.dt);
            if (shot.watch) |watch| body.examination.look(body, look, shot.shared.walls(), watch, shot.dt);

            const is_near = math.length(@as(V3, look.feet) - eye) < face_reach;
            casts.items[self.shown_count] = describe(shot.room, doll, body, is_near) orelse break;
            self.shown[self.shown_count] = doll;
            self.shown_count += 1;
        }
        if (shot.count % 256 == 0) self.forgetOld(shot.count);
        return casts.address;
    }

    /// Whoever was not in the last picture leaves the pile, so that there is always a place for everyone who is. They may be
    /// anywhere when they are seen again.
    fn leaveUnseen(self: *Crowd, count: u64) void {
        var each = self.bodies.valueIterator();
        while (each.next()) |body| {
            if (body.*.last_used + 1 < count) body.*.vanish(self.pile);
        }
    }

    fn bodyOf(self: *Crowd, key: Key, model: *const Model) !*Body {
        if (self.bodies.get(key)) |known| return known;
        try self.bodies.ensureUnusedCapacity(self.gpa, 1);
        const body = try self.gpa.create(Body);
        errdefer self.gpa.destroy(body);
        body.* = try .init(self.gpa, model);
        self.bodies.putAssumeCapacity(key, body);
        return body;
    }

    /// Nothing when there is no room left.
    fn describe(room: *Room, doll: *const Doll, body: *const Body, is_near: bool) ?layout.Cast {
        const model = doll.model;
        const has_face = is_near and model.soft_count > 0;
        const joints = room.take(layout.Bone, model.parts.joints.len) orelse return null;
        const soft = room.take(layout.Soft, if (has_face) model.soft_count else 0) orelse return null;
        // Up close every character has materials of its own, because expressions may change them.
        const toons = room.take(layout.Toon, if (has_face) model.parts.materials.len else 0) orelse return null;

        body.writeJoints(joints.items);
        if (has_face) {
            body.face.writeMaterials(body, toons.items);
            body.face.writePoints(body, soft.items);
        }
        return .{
            .vertices = doll.vertices.address,
            .toons = if (has_face) toons.address else doll.toons.address,
            .joints = joints.address,
            .soft = soft.address,
            .soft_first = model.first_soft,
            .soft_count = @intCast(soft.items.len),
            .picture = doll.picture,
        };
    }

    fn forgetOld(self: *Crowd, count: u64) void {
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

    pub fn draw(self: *const Crowd, canvas: *const drawing.Canvas, what: What) void {
        const commands = canvas.commands;
        for (self.shown[0..self.shown_count], 0..) |doll, who| {
            const parts = doll.model.parts;
            device.CmdBindIndexBuffer(commands, doll.indices.handle, 0, c.VK_INDEX_TYPE_UINT32);
            for (parts.pieces) |piece| {
                const toon = parts.materials[piece.material];
                const only_for_own_eyes = piece.seen_by == .self;
                if (only_for_own_eyes or !belongs(toon, what)) continue;

                device.CmdSetCullMode(commands, hiddenSide(toon, what));
                canvas.say(@intCast(who), .{ piece.first_joint, piece.material });
                device.CmdDrawIndexed(commands, piece.count, 1, piece.first, 0, 0);
            }
        }
    }
};

fn belongs(toon: layout.Toon, what: What) bool {
    return switch (what) {
        .shadow, .solid => !toon.clear(),
        .line => toon.outlined(),
        .clear => toon.clear(),
    };
}

/// An outline is the inside of a slightly larger body.
fn hiddenSide(toon: layout.Toon, what: What) u32 {
    if (what == .line) return c.VK_CULL_MODE_FRONT_BIT;
    const shows_both = toon.mode.both_sides or what == .shadow;
    return if (shows_both) c.VK_CULL_MODE_NONE else c.VK_CULL_MODE_BACK_BIT;
}
