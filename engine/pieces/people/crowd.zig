const std = @import("std");
const math = @import("math");
const shaders = @import("shaders");
const vk = @import("vulkan");
const drawing = @import("drawing");
const Body = @import("people").Body;
const Company = @import("people").Company;
const Level = @import("people").Level;
const Model = @import("people").Model;
const layout = @import("people").layout;
const Tissue = layout.Toon.Tissue;
const Doll = @import("doll.zig").Doll;
const max_scans = @import("bridge").max_scans;
const Bindings = drawing.Bindings;
const Room = drawing.Room;
const DrawBody = @import("people").DrawBody;
const max_bodies = @import("people").max_bodies;
const V3 = math.V3;
const c = vk.c;
const device = vk.device;

/// Faces move where a metre is at least so many pixels long. If it is shorter, nobody can tell.
const face_pixels = 55;
/// The same for what eyes mirror.
const wet_pixels = 150;
/// Everybody is inside of a ball around the hips that is so large, whatever arms and legs do, in metres.
const ball = 1.5;

/// What of a body is drawn at once.
const What = enum { shadow, solid, line, clear };

/// Everyone in the picture: the models on the GPU, and where each body is right now.
pub const Crowd = struct {
    gpa: std.mem.Allocator,
    dolls: []Doll,
    company: Company,
    /// Where the points of one face are added up. The memory of the graphics card is slow to read, so it only gets the sums.
    sums: []layout.Soft,
    shown: [max_bodies]Shown = undefined,
    shown_count: usize = 0,

    /// Somebody who is in this picture.
    const Shown = struct {
        doll: *const Doll,
        middle: V3,
        /// Where the eye sees them. A shadow never needs more.
        level: usize,
        /// Whether what their eyes mirror can be seen.
        is_wet: bool,
        only_arms: bool,

        fn seen(self: Shown) *const Level {
            return if (self.only_arms) &self.doll.model.arms else &self.doll.model.levels[self.level];
        }
    };

    /// The models must live as long as this does.
    pub fn init(gpa: std.mem.Allocator, gpu: *vk.Gpu, bindings: *Bindings, models: []const Model, scans_before: usize) !Crowd {
        var company: Company = try .init(gpa, models);
        errdefer company.free();
        var most_soft: usize = 0;
        for (models) |model| most_soft = @max(most_soft, model.levels[0].soft_count);
        const sums = try gpa.alloc(layout.Soft, most_soft);
        errdefer gpa.free(sums);
        const dolls = try gpa.alloc(Doll, models.len);
        // The renderer lists the scans of all files after those that a game could name.
        var first_scan = max_scans + scans_before;
        for (models, dolls) |*model, *doll| {
            doll.* = try .init(gpa, gpu, bindings, model, @intCast(first_scan));
            first_scan += model.parts.scans.len;
        }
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

            const pixels = pixelsInMetre(shot.frame, math.length(body.eyes() - eye));
            const shown: Shown = .{
                .doll = doll,
                .middle = body.middle(),
                .level = doll.model.levelFor(pixels),
                .is_wet = pixels > wet_pixels and !look.only_arms,
                .only_arms = look.only_arms,
            };
            casts.items[self.shown_count] = self.describe(shot.room, shown, body, pixels > face_pixels) orelse break;
            self.shown[self.shown_count] = shown;
            self.shown_count += 1;
        }
        return casts.address;
    }

    /// Nothing when there is no room left.
    fn describe(self: *Crowd, room: *Room, shown: Shown, body: *const Body, moves: bool) ?layout.Cast {
        const doll = shown.doll;
        const model = doll.model;
        const level = shown.seen();
        const has_face = moves and level.soft_count > 0;
        const joints = room.take(layout.Bone, model.parts.joints.len) orelse return null;
        const soft = room.take(layout.Soft, if (has_face) level.soft_count else 0) orelse return null;
        // Up close every character has materials of its own, because expressions may change them.
        const toons = room.take(layout.Toon, if (has_face) model.parts.materials.len else 0) orelse return null;

        body.writeJoints(joints.items);
        if (has_face) {
            body.face.writeMaterials(body, toons.items);
            const sums = self.sums[0..level.soft_count];
            body.face.addPoints(body, sums);
            @memcpy(soft.items, sums);
        }
        return .{
            .vertices = doll.vertices.address,
            .toons = if (has_face) toons.address else doll.toons.address,
            .joints = joints.address,
            .soft = soft.address,
            .wet = doll.wet.address,
            .soft_first = model.first_soft,
            .soft_count = @intCast(soft.items.len),
            .picture = doll.picture,
            .mouth = body.face.mouthOpen(model.parts.faces),
            .hair_width = level.hair_width,
            .first_scan = doll.first_scan,
        };
    }

    /// Over the eyes that are drawn already.
    pub fn drawWet(self: *const Crowd, canvas: *const drawing.Canvas) void {
        for (self.shown[0..self.shown_count], 0..) |shown, who| {
            const wet = shown.doll.model.levels[shown.level].wet;
            if (!shown.is_wet or wet.count == 0) continue;
            device.CmdSetCullMode(canvas.commands, c.VK_CULL_MODE_NONE);
            canvas.say(@intCast(who), .{ 0, 0 });
            device.CmdDraw(canvas.commands, wet.count, 1, wet.first, 0);
        }
    }

    pub fn draw(self: *const Crowd, canvas: *const drawing.Canvas, what: What) void {
        self.drawPieces(canvas, what, .none);
    }

    /// Whether anybody has some of it.
    pub fn shows(self: *const Crowd, tissue: Tissue) bool {
        for (self.shown[0..self.shown_count]) |shown| {
            for (shown.doll.model.parts.materials) |material| if (material.mode.tissue == tissue) return true;
        }
        return false;
    }

    /// Everything that is made of it.
    pub fn drawTissue(self: *const Crowd, canvas: *const drawing.Canvas, tissue: Tissue) void {
        self.drawPieces(canvas, .solid, tissue);
    }

    fn drawPieces(self: *const Crowd, canvas: *const drawing.Canvas, what: What, tissue: Tissue) void {
        const commands = canvas.commands;
        const view = canvas.sight();
        for (self.shown[0..self.shown_count], 0..) |shown, who| {
            if (view.sees(shown.middle, ball) == null) continue;
            const model = shown.doll.model;
            // Arms without a body would throw a strange shadow.
            if (shown.only_arms and what == .shadow) continue;
            const level = if (what == .shadow) &model.levels[@max(shown.level, model.levelFor(texelsInMetre(view)))] else shown.seen();
            device.CmdBindIndexBuffer(commands, shown.doll.indices.handle, 0, c.VK_INDEX_TYPE_UINT32);
            for (level.pieces) |piece| {
                const toon = model.parts.materials[piece.material];
                if (!belongs(toon, what, tissue)) continue;

                device.CmdSetCullMode(commands, hiddenSide(toon, what));
                canvas.say(@intCast(who), .{ piece.first_joint, piece.material });
                device.CmdDrawIndexed(commands, piece.count, 1, piece.first, 0, 0);
            }
        }
    }
};

/// How long something is on the screen that is one metre long and so far away.
fn pixelsInMetre(frame: *const shaders.Frame, far: f32) f32 {
    const high: f32 = @floatFromInt(frame.drawn[1]);
    return high / (2 * frame.tan_y * @max(far, 0.01));
}

/// The same in a shadow map.
fn texelsInMetre(view: drawing.View) f32 {
    const sun = view.frame.suns[view.number - 1];
    const across: V3 = .{ sun[0], sun[4], sun[8] };
    return math.length(across) / (2 * view.frame.shadow_texel);
}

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
