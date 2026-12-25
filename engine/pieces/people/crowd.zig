const std = @import("std");
const math = @import("math");
const shaders = @import("shaders");
const vk = @import("vulkan");
const drawing = @import("drawing");
const Body = @import("people").Body;
const Company = @import("people").Company;
const Model = @import("people").Model;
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
/// What of a body is drawn at once.
const What = enum { shadow, solid, line, clear };

/// Everyone in the picture: the models on the GPU, and where each body is right now.
pub const Crowd = struct {
    gpa: std.mem.Allocator,
    dolls: []Doll,
    company: Company,
    /// Where the points of one face are added up. The memory of the graphics card is slow to read, so it only gets the sums.
    sums: []layout.Soft,
    /// Whose models to draw now.
    shown: [max_bodies]*const Doll = undefined,
    /// Whether what their eyes mirror can be seen.
    are_wet: [max_bodies]bool = undefined,
    shown_count: usize = 0,

    /// The models must live as long as this does.
    pub fn init(gpa: std.mem.Allocator, gpu: *vk.Gpu, bindings: *Bindings, models: []const Model) !Crowd {
        var company: Company = try .init(gpa, models);
        errdefer company.free();
        var most_soft: usize = 0;
        for (models) |model| most_soft = @max(most_soft, model.soft_count);
        const sums = try gpa.alloc(layout.Soft, most_soft);
        errdefer gpa.free(sums);
        const dolls = try gpa.alloc(Doll, models.len);
        for (models, dolls) |*model, *doll| doll.* = try .init(gpa, gpu, bindings, model);
        return .{ .gpa = gpa, .dolls = dolls, .company = company, .sums = sums };
    }

    pub fn free(self: *Crowd, gpu: *vk.Gpu) void {
        for (self.dolls) |doll| doll.free(gpu);
        self.gpa.free(self.dolls);
        self.gpa.free(self.sums);
        self.company.free();
    }

    /// Moves everyone and writes their bones for the GPU. Gives one `Cast` for each who is shown.
    pub fn animate(self: *Crowd, shot: *const drawing.Shot, looks: []const DrawBody) !shaders.At(layout.Cast) {
        const eye: V3 = shot.frame.eye;
        const casts = shot.room.take(layout.Cast, looks.len) orelse return error.NoRoom;
        self.shown_count = 0;
        try self.company.move(looks, shot.shared.walls(), .{
            .dt = shot.dt,
            .eye = eye,
            .light = shot.frame.sun_direction,
            .day = shot.frame.day,
            .things = shot.shared.movingThings(),
            .watch = shot.watch,
        });
        for (looks) |look| {
            const body = self.company.bodyOf(look) orelse continue;
            const doll = &self.dolls[look.model];

            const is_near = math.length(@as(V3, look.feet) - eye) < face_reach;
            casts.items[self.shown_count] = self.describe(shot.room, doll, body, is_near) orelse break;
            self.shown[self.shown_count] = doll;
            self.are_wet[self.shown_count] = math.length(body.eyes() - eye) * shot.frame.tan_y < wet_reach;
            self.shown_count += 1;
        }
        return casts.address;
    }

    /// Nothing when there is no room left.
    fn describe(self: *Crowd, room: *Room, doll: *const Doll, body: *Body, is_near: bool) ?layout.Cast {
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
            .joints_before = if (body.was_there) before.address else joints.address,
            .soft = soft.address,
            .wet = doll.wet.address,
            .soft_first = model.first_soft,
            .soft_count = @intCast(soft.items.len),
            .picture = doll.picture,
            .mouth = body.face.mouthOpen(model.parts.faces),
        };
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
