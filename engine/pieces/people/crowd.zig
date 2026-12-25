const std = @import("std");
const math = @import("math");
const shaders = @import("shaders");
const vk = @import("vulkan");
const drawing = @import("drawing");
const Around = @import("people").Around;
const Body = @import("people").Body;
const Model = @import("people").Model;
const Pile = @import("people").Pile;
const Sight = @import("people").Sight;
const layout = @import("people").layout;
const Tissue = layout.Toon.Tissue;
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
/// What eyes mirror is seen this near, where the picture is as high as it is far away. A closer look sees it from further.
const wet_reach = 3.6;
/// A body that was not drawn for so many pictures is forgotten.
const patience = 600;

/// What of a body is drawn at once.
const What = enum { shadow, solid, line, clear };

/// The eye that sees this picture. Nobody in it has this key.
const viewer = std.math.maxInt(u32);

/// Everyone in the picture: the models on the GPU, and where each body is right now.
pub const Crowd = struct {
    gpa: std.mem.Allocator,
    dolls: []Doll,
    /// Everyone who was drawn lately.
    bodies: std.AutoHashMapUnmanaged(Key, *Body) = .empty,
    pile: *Pile,
    /// Where the points of one face are added up. The memory of the graphics card is slow to read, so it only gets the sums.
    sums: []layout.Soft,
    /// Whose models to draw now.
    shown: [max_bodies]*const Doll = undefined,
    /// Whether what their eyes mirror can be seen.
    are_wet: [max_bodies]bool = undefined,
    shown_count: usize = 0,

    const Key = struct { model: u32, key: u32 };

    /// The models must live as long as this does.
    pub fn init(gpa: std.mem.Allocator, gpu: *vk.Gpu, bindings: *Bindings, models: []const Model) !Crowd {
        const pile: *Pile = try .create(gpa);
        errdefer gpa.destroy(pile);
        var most_soft: usize = 0;
        for (models) |model| most_soft = @max(most_soft, model.soft_count);
        const sums = try gpa.alloc(layout.Soft, most_soft);
        errdefer gpa.free(sums);
        const dolls = try gpa.alloc(Doll, models.len);
        for (models, dolls) |*model, *doll| doll.* = try .init(gpa, gpu, bindings, model);
        return .{ .gpa = gpa, .dolls = dolls, .pile = pile, .sums = sums };
    }

    pub fn free(self: *Crowd, gpu: *vk.Gpu) void {
        for (self.dolls) |doll| doll.free(gpu);
        self.gpa.free(self.dolls);
        self.gpa.free(self.sums);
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
        const eye: V3 = shot.frame.eye;
        const casts = shot.room.take(layout.Cast, looks.len) orelse return error.NoRoom;
        self.shown_count = 0;
        self.leaveUnseen(shot.count);
        self.pile.notice(shot.shared.movingThings());
        self.pile.step(shot.shared.walls(), shot.dt);

        var sights: [max_bodies + 1]Sight = undefined;
        const around: Around = .{
            .sights = self.findSights(&sights, eye, looks),
            .light = shot.frame.sun_direction,
            .day = shot.frame.day,
        };
        for (looks) |look| {
            if (look.model >= self.dolls.len) continue;
            const doll = &self.dolls[look.model];
            const body = try self.bodyOf(.{ .model = look.model, .key = look.key }, doll.model);
            const was_there = body.last_used + 1 == shot.count;
            body.last_used = shot.count;
            body.step(look, around, shot.shared.walls(), self.pile, shot.dt);
            if (shot.watch) |watch| body.examination.look(body, look, shot.shared.walls(), watch, shot.dt);

            const is_near = math.length(@as(V3, look.feet) - eye) < face_reach;
            casts.items[self.shown_count] = self.describe(shot.room, doll, body, was_there, is_near) orelse break;
            self.shown[self.shown_count] = doll;
            self.are_wet[self.shown_count] = math.length(body.eyes() - eye) * shot.frame.tan_y < wet_reach;
            self.shown_count += 1;
        }
        if (shot.count % 256 == 0) self.forgetOld(shot.count);
        return casts.address;
    }

    /// What everybody can look at: who watches, and the faces of all others, above all of those who talk or run.
    fn findSights(self: *const Crowd, out: []Sight, eye: V3, looks: []const DrawBody) []const Sight {
        out[0] = .{ .who = viewer, .at = eye, .pull = 1.3 };
        var count: usize = 1;
        for (looks) |look| {
            const body = self.bodies.get(.{ .model = look.model, .key = look.key }) orelse continue;
            const talks: f32 = @reduce(.Max, @as(@Vector(5, f32), look.mouth));
            out[count] = .{ .who = look.key, .at = body.eyes(), .pull = 1 + 3 * talks + 0.25 * @min(math.length(@as(V3, look.velocity)), 6) };
            count += 1;
        }
        return out[0..count];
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
        body.* = try .init(self.gpa, model, key.key);
        self.bodies.putAssumeCapacity(key, body);
        return body;
    }

    /// Nothing when there is no room left.
    fn describe(self: *Crowd, room: *Room, doll: *const Doll, body: *Body, was_there: bool, is_near: bool) ?layout.Cast {
        const model = doll.model;
        const has_face = is_near and model.soft_count > 0;
        const joints = room.take(layout.Bone, body.joints.len) orelse return null;
        const before = room.take(layout.Bone, body.joints.len) orelse return null;
        const soft = room.take(layout.Soft, if (has_face) model.soft_count else 0) orelse return null;
        // Up close every character has materials of its own, because expressions may change them.
        const toons = room.take(layout.Toon, if (has_face) model.parts.materials.len else 0) orelse return null;

        @memcpy(before.items, body.joints);
        body.writeJoints(body.joints);
        @memcpy(joints.items, body.joints);
        if (has_face) {
            body.face.writeMaterials(body, toons.items);
            const sums = self.sums[0..model.soft_count];
            body.face.addPoints(body, sums);
            @memcpy(soft.items, sums);
        }
        return .{
            .vertices = doll.vertices.address,
            .toons = if (has_face) toons.address else doll.toons.address,
            .joints = joints.address,
            .joints_before = if (was_there) before.address else joints.address,
            .soft = soft.address,
            .wet = doll.wet.address,
            .soft_first = model.first_soft,
            .soft_count = @intCast(soft.items.len),
            .picture = doll.picture,
            .mouth = body.face.mouthOpen(model.parts.faces),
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

    /// Over the eyes that are drawn already.
    pub fn drawWet(self: *const Crowd, canvas: *const drawing.Canvas) void {
        for (self.shown[0..self.shown_count], self.are_wet[0..self.shown_count], 0..) |doll, is_wet, who| {
            if (!is_wet) continue;
            device.CmdSetCullMode(canvas.commands, c.VK_CULL_MODE_NONE);
            canvas.say(@intCast(who), .{ 0, 0 });
            device.CmdDraw(canvas.commands, @intCast(doll.model.eyes.wet.len), 1, 0, 0);
        }
    }

    pub fn draw(self: *const Crowd, canvas: *const drawing.Canvas, what: What) void {
        self.drawPieces(canvas, what, .none);
    }

    /// Whether anybody has some of it.
    pub fn shows(self: *const Crowd, tissue: Tissue) bool {
        for (self.shown[0..self.shown_count]) |doll| {
            for (doll.model.parts.materials) |material| if (material.mode.tissue == tissue) return true;
        }
        return false;
    }

    /// Everything that is made of it.
    pub fn drawTissue(self: *const Crowd, canvas: *const drawing.Canvas, tissue: Tissue) void {
        self.drawPieces(canvas, .solid, tissue);
    }

    fn drawPieces(self: *const Crowd, canvas: *const drawing.Canvas, what: What, tissue: Tissue) void {
        const commands = canvas.commands;
        for (self.shown[0..self.shown_count], 0..) |doll, who| {
            const parts = doll.model.parts;
            device.CmdBindIndexBuffer(commands, doll.indices.handle, 0, c.VK_INDEX_TYPE_UINT32);
            for (parts.pieces) |piece| {
                const toon = parts.materials[piece.material];
                const only_for_own_eyes = piece.seen_by == .self;
                if (only_for_own_eyes or !belongs(toon, what, tissue)) continue;

                device.CmdSetCullMode(commands, hiddenSide(toon, what));
                canvas.say(@intCast(who), .{ piece.first_joint, piece.material });
                device.CmdDrawIndexed(commands, piece.count, 1, piece.first, 0, 0);
            }
        }
    }
};

fn belongs(toon: layout.Toon, what: What, tissue: Tissue) bool {
    if (what == .shadow) return !toon.clear();
    if (tissue != .none or toon.mode.tissue != .none) return toon.mode.tissue == tissue;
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
