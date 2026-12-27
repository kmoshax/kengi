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
const move = @import("moving").move;
const Ball = Body.Ball;
const Doll = @import("doll.zig").Doll;
const Portion = @import("doll.zig").Portion;
const Sides = @import("doll.zig").Sides;
const Way = @import("doll.zig").Way;
const Range = drawing.Things.Range;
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
/// More points than this are not moved by faces in one picture, which are 5 MB.
const most_soft_points = 160_000;

/// Whoever has their eyes this near to the ones that see the picture is not drawn, in metres. One would look into their head.
const head_to_head = 0.35;

/// Everyone in the picture: the models on the GPU, and where each body is right now.
pub const Crowd = struct {
    gpa: std.mem.Allocator,
    /// For whatever lives as long as this does.
    arena: std.heap.ArenaAllocator,
    dolls: []Doll,
    company: Company,
    /// The corners of all dolls.
    indices: vk.Buffer(u32),
    /// Where the points of one face are added up. The memory of the graphics card is slow to read, so it only gets the sums.
    sums: []layout.Soft,
    /// So many more of them may move in this picture. Whoever comes later keeps a still face.
    soft_left: usize = 0,
    /// Who is there now.
    shown: [max_bodies]Shown = undefined,
    shown_count: usize = 0,
    /// What there is of them to draw.
    bodies: Ranges = .initFill(.initFill(.{})),
    /// The same of those who see only their own arms. Arms without a body would throw a strange shadow, except on each other.
    arms: Ranges = .initFill(.initFill(.{})),

    const Ranges = std.EnumArray(Way, std.EnumArray(Sides, Range));

    const Shown = struct {
        doll: *const Doll,
        ball: Ball,
        /// Where the eye sees them. Shadows may be rougher, but never need more.
        level: usize,
        /// Whether what their eyes mirror can be seen.
        is_wet: bool,
        only_arms: bool,

        fn seen(self: Shown) *const Level {
            return if (self.only_arms) &self.doll.model.arms else &self.doll.model.levels[self.level];
        }
    };

    /// The models must live as long as this does.
    pub fn init(gpa: std.mem.Allocator, io: std.Io, gpu: *vk.Gpu, bindings: *Bindings, models: []const Model, scans_before: usize) !Crowd {
        var company: Company = try .init(gpa, io, models);
        errdefer company.free(gpa);
        var most_soft: usize = 0;
        for (models) |model| most_soft = @max(most_soft, model.levels[0].soft_count);
        var arena: std.heap.ArenaAllocator = .init(gpa);
        errdefer arena.deinit();
        const sums = try arena.allocator().alloc(layout.Soft, most_soft);

        var corners: std.ArrayList(u32) = .empty;
        defer corners.deinit(gpa);
        const dolls = try arena.allocator().alloc(Doll, models.len);
        // The renderer lists the scans of all files after those that a game could name.
        var first_scan = max_scans + scans_before;
        for (models, dolls) |*model, *doll| {
            doll.* = try .init(arena.allocator(), gpa, gpu, bindings, model, @intCast(first_scan), &corners);
            first_scan += model.parts.scans.len;
        }
        return .{ .gpa = gpa, .arena = arena, .dolls = dolls, .company = company, .indices = try .with(gpu, corners.items), .sums = sums };
    }

    pub fn free(self: *Crowd, gpu: *vk.Gpu) void {
        for (self.dolls) |doll| doll.free(gpu);
        self.indices.free(gpu);
        self.company.free(self.gpa);
        self.arena.deinit();
    }

    /// Moves everyone and writes their bones for the GPU. Gives one `Cast` for each who is shown.
    pub fn animate(self: *Crowd, shot: *const drawing.Shot, looks: []const DrawBody) !shaders.At(layout.Cast) {
        const eye: V3 = shot.frame.eye;
        const casts = shot.room.take(layout.Cast, looks.len) orelse return error.NoRoom;
        self.shown_count = 0;
        try move(&self.company, self.gpa, shot.shared, &.{
            .dt = shot.dt,
            .eye = eye,
            .light = shot.frame.sun_direction,
            .day = shot.frame.day,
            .things = shot.shared.movingThings(),
            .watch = shot.watch,
        });
        self.company.tellWhoLies(&shot.shared.pieces.people);
        self.soft_left = most_soft_points;
        for (looks) |look| {
            const body = self.company.bodyOf(look) orelse continue;
            const doll = &self.dolls[look.model];

            const far = math.length(body.eyes() - eye);
            if (!look.only_arms and far < head_to_head) continue;
            const pixel = pixelAt(shot.frame, far);
            const shown: Shown = .{
                .doll = doll,
                .ball = if (look.only_arms) .{ .middle = eye, .radius = shaders.front_ends } else body.ball(),
                .level = doll.model.levelFor(pixel),
                .is_wet = pixel * wet_pixels < 1,
                .only_arms = look.only_arms,
            };
            casts.items[self.shown_count] = self.describe(shot.room, shown, body, pixel * face_pixels < 1) orelse break;
            self.shown[self.shown_count] = shown;
            self.shown_count += 1;
        }
        self.bodies = try self.addThings(shot.things, .{ .only_arms = false });
        self.arms = try self.addThings(shot.things, .{ .only_arms = true });
        return casts.address;
    }

    /// Whatever is drawn in the same way follows each other, so that it can be drawn at once.
    fn addThings(self: *const Crowd, things: *drawing.Things, of: struct { only_arms: bool }) !Ranges {
        var ranges: Ranges = undefined;
        for (std.enums.values(Way)) |way| for (std.enums.values(Sides)) |sides| {
            const first = things.count();
            for (self.shown[0..self.shown_count], 0..) |shown, who| {
                if (shown.only_arms != of.only_arms) continue;
                if (way == .wet and !shown.is_wet) continue;
                if (shown.only_arms) {
                    try addPortions(things, shown, shown.doll.arms.get(way).get(sides), @intCast(who), .{});
                } else {
                    try addLevels(things, shown, way, sides, @intCast(who));
                }
            }
            ranges.getPtr(way).set(sides, try things.since(first, if (way.isClear()) .clear else .solid));
        };
        return ranges;
    }

    /// The level that the eye sees, and for shadow maps all rougher ones. The shader takes one of them.
    fn addLevels(things: *drawing.Things, shown: Shown, way: Way, sides: Sides, who: u32) !void {
        const levels = shown.doll.levels;
        const last = if (way.throwsShadow()) levels.len - 1 else shown.level;
        for (shown.level..last + 1) |level| try addPortions(things, shown, levels[level].get(way).get(sides), who, .{
            .finest = if (level == shown.level) 0 else shown.doll.model.pixelFor(level),
            .coarsest = if (level == last) std.math.inf(f32) else shown.doll.model.pixelFor(level + 1),
        });
    }

    /// They are drawn where a pixel shows at least and at most so many metres.
    const Pixels = struct { finest: f32 = 0, coarsest: f32 = std.math.inf(f32) };

    fn addPortions(things: *drawing.Things, shown: Shown, portions: []const Portion, who: u32, pixels: Pixels) !void {
        for (portions) |portion| try things.add(&.{.{
            .middle = shown.ball.middle,
            .radius = shown.ball.radius,
            .finest = pixels.finest,
            .coarsest = @min(pixels.coarsest, portion.size),
            .first = portion.first,
            .count = portion.count,
            .number = who << layout.part_bits | portion.part,
        }});
    }

    /// Nothing when there is no room left.
    fn describe(self: *Crowd, room: *Room, shown: Shown, body: *Body, moves: bool) ?layout.Cast {
        const doll = shown.doll;
        const model = doll.model;
        const level = shown.seen();
        const has_face = moves and level.soft_count > 0 and self.soft_left >= level.soft_count;
        if (has_face) self.soft_left -= level.soft_count;
        const joints = room.take(layout.Bone, body.joints.len) orelse return null;
        const before = room.take(layout.Bone, body.joints.len) orelse return null;
        const soft = room.take(layout.Soft, if (has_face) level.soft_count else 0) orelse return null;
        // Up close every character has materials of its own, because expressions may change them.
        const toons = room.take(layout.Toon, if (has_face) model.parts.materials.len else 0) orelse return null;

        @memcpy(before.items, body.joints);
        body.writeJoints(body.joints);
        @memcpy(joints.items, body.joints);
        if (has_face) {
            body.face.writeMaterials(body, toons.items);
            const sums = self.sums[0..level.soft_count];
            body.face.addPoints(body, sums);
            @memcpy(soft.items, sums);
        }
        return .{
            .vertices = doll.vertices.address,
            .toons = if (has_face) toons.address else doll.toons.address,
            .parts = doll.parts.address,
            .joints = joints.address,
            .joints_before = if (body.was_there) before.address else joints.address,
            .soft = soft.address,
            .wet = doll.wet.address,
            .soft_first = model.first_soft,
            .soft_count = @intCast(soft.items.len),
            .own = doll.pointsOf(body.somebody),
            .own_first = model.first_own,
            .picture = doll.picture,
            .mouth = body.face.mouthOpen(model.parts.faces),
            .hair_width = level.hair_width,
            .is_in_front = @intFromBool(shown.only_arms),
            .first_scan = doll.first_scan,
            .features = featuresOf(body),
        };
    }

    fn featuresOf(body: *const Body) layout.Features {
        var features: layout.Features = if (body.somebody) |number| body.model.parts.people[number].features else .{};
        if (body.tone >= 0) features.tone = body.tone;
        return features;
    }

    /// Everybody in one way.
    pub fn draw(self: *const Crowd, canvas: *const drawing.Canvas, way: Way) void {
        for (std.enums.values(Sides)) |sides| {
            device.CmdSetCullMode(canvas.commands, hiddenSide(way, sides));
            canvas.draw(self.bodies.get(way).get(sides));
            canvas.draw(self.arms.get(way).get(sides));
        }
    }

    /// Everything solid throws one, from both sides.
    pub fn drawShadows(self: *const Crowd, canvas: *const drawing.Canvas, whose: enum { bodies, arms }) void {
        const ranges = if (whose == .bodies) &self.bodies else &self.arms;
        device.CmdSetCullMode(canvas.commands, c.VK_CULL_MODE_NONE);
        for (std.enums.values(Way)) |way| {
            if (!way.throwsShadow()) continue;
            for (std.enums.values(Sides)) |sides| canvas.draw(ranges.get(way).get(sides));
        }
    }
};

/// Metres that a pixel shows so far away.
fn pixelAt(frame: *const shaders.Frame, far: f32) f32 {
    return 2 * frame.tan_y * @max(far, 0.01) / @as(f32, @floatFromInt(frame.drawn[1]));
}

/// An outline is the inside of a slightly larger body.
fn hiddenSide(way: Way, sides: Sides) u32 {
    if (way == .line) return c.VK_CULL_MODE_FRONT_BIT;
    return if (sides == .both) c.VK_CULL_MODE_NONE else c.VK_CULL_MODE_BACK_BIT;
}
