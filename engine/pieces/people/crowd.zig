const std = @import("std");
const math = @import("math");
const shaders = @import("shaders");
const vk = @import("vulkan");
const drawing = @import("drawing");
const Body = @import("people").Body;
const Company = @import("people").Company;
const Model = @import("people").Model;
const layout = @import("people").layout;
const Ball = Body.Ball;
const Doll = @import("doll.zig").Doll;
const Sides = @import("doll.zig").Sides;
const Way = @import("doll.zig").Way;
const Range = drawing.Things.Range;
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

/// Everyone in the picture: the models on the GPU, and where each body is right now.
pub const Crowd = struct {
    /// For whatever lives as long as this does.
    arena: std.heap.ArenaAllocator,
    dolls: []Doll,
    company: Company,
    /// The corners of all dolls.
    indices: vk.Buffer(u32),
    /// Where the points of one face are added up. The memory of the graphics card is slow to read, so it only gets the sums.
    sums: []layout.Soft,
    /// Who is there now.
    shown: [max_bodies]Shown = undefined,
    shown_count: usize = 0,
    /// What there is of them to draw.
    ranges: std.EnumArray(Way, std.EnumArray(Sides, Range)) = .initFill(.initFill(.{})),

    const Shown = struct { doll: *const Doll, ball: Ball };

    /// The models must live as long as this does.
    pub fn init(gpa: std.mem.Allocator, gpu: *vk.Gpu, bindings: *Bindings, models: []const Model) !Crowd {
        var company: Company = try .init(gpa, models);
        errdefer company.free();
        var most_soft: usize = 0;
        for (models) |model| most_soft = @max(most_soft, model.soft_count);
        var arena: std.heap.ArenaAllocator = .init(gpa);
        errdefer arena.deinit();
        const sums = try arena.allocator().alloc(layout.Soft, most_soft);

        var corners: std.ArrayList(u32) = .empty;
        defer corners.deinit(gpa);
        const dolls = try arena.allocator().alloc(Doll, models.len);
        for (models, dolls) |*model, *doll| doll.* = try .init(arena.allocator(), gpa, gpu, bindings, model, &corners);
        return .{ .arena = arena, .dolls = dolls, .company = company, .indices = try .with(gpu, corners.items), .sums = sums };
    }

    pub fn free(self: *Crowd, gpu: *vk.Gpu) void {
        for (self.dolls) |doll| doll.free(gpu);
        self.indices.free(gpu);
        self.company.free();
        self.arena.deinit();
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
            self.shown[self.shown_count] = .{ .doll = doll, .ball = body.ball() };
            self.shown_count += 1;
        }
        try self.addThings(shot);
        return casts.address;
    }

    /// Whatever is drawn in the same way follows each other, so that it can be drawn at once.
    fn addThings(self: *Crowd, shot: *const drawing.Shot) !void {
        const pixel_of_wet_reach = 2 * wet_reach / @as(f32, @floatFromInt(shot.frame.drawn[1]));
        for (std.enums.values(Way)) |way| for (std.enums.values(Sides)) |sides| {
            const first = shot.things.count();
            for (self.shown[0..self.shown_count], 0..) |shown, who| for (shown.doll.portions.get(way).get(sides)) |portion| {
                _ = try shot.things.add(&.{.{
                    .middle = shown.ball.middle,
                    .radius = shown.ball.radius,
                    .coarsest = if (way == .wet) pixel_of_wet_reach else portion.size,
                    .first = portion.first,
                    .count = portion.count,
                    .number = @intCast(who << layout.part_bits | portion.part),
                }});
            };
            self.ranges.getPtr(way).set(sides, shot.things.since(first));
        };
    }

    /// Nothing when there is no room left.
    fn describe(self: *Crowd, room: *Room, doll: *const Doll, body: *const Body, is_near: bool) ?layout.Cast {
        const model = doll.model;
        const has_face = is_near and model.soft_count > 0;
        const joints = room.take(layout.Bone, model.parts.joints.len) orelse return null;
        const soft = room.take(layout.Soft, if (has_face) model.soft_count else 0) orelse return null;
        // Up close every character has materials of its own, because expressions may change them.
        const toons = room.take(layout.Toon, if (has_face) model.parts.materials.len else 0) orelse return null;

        body.writeJoints(joints.items);
        if (has_face) {
            body.face.writeMaterials(body, toons.items);
            const sums = self.sums[0..model.soft_count];
            body.face.addPoints(body, sums);
            @memcpy(soft.items, sums);
        }
        return .{
            .vertices = doll.vertices.address,
            .toons = if (has_face) toons.address else doll.toons.address,
            .parts = doll.parts.address,
            .joints = joints.address,
            .soft = soft.address,
            .wet = doll.wet.address,
            .soft_first = model.first_soft,
            .soft_count = @intCast(soft.items.len),
            .picture = doll.picture,
            .mouth = body.face.mouthOpen(model.parts.faces),
        };
    }

    /// Everybody in one way.
    pub fn draw(self: *const Crowd, canvas: *const drawing.Canvas, way: Way) void {
        for (std.enums.values(Sides)) |sides| {
            device.CmdSetCullMode(canvas.commands, hiddenSide(way, sides));
            canvas.draw(self.ranges.get(way).get(sides));
        }
    }

    /// Everything solid throws one, from both sides. All of it follows each other.
    pub fn drawShadows(self: *const Crowd, canvas: *const drawing.Canvas) void {
        const first = self.ranges.get(.solid).get(.front).first;
        const after = self.ranges.get(.line).get(.front).first;
        device.CmdSetCullMode(canvas.commands, c.VK_CULL_MODE_NONE);
        canvas.draw(.{ .first = first, .count = after - first });
    }
};

/// An outline is the inside of a slightly larger body.
fn hiddenSide(way: Way, sides: Sides) u32 {
    if (way == .line) return c.VK_CULL_MODE_FRONT_BIT;
    return if (sides == .both) c.VK_CULL_MODE_NONE else c.VK_CULL_MODE_BACK_BIT;
}
