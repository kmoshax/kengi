//! How people are drawn. drawing.zig in `drawing` says what the renderer asks.
const std = @import("std");
const shaders = @import("shaders");
const vk = @import("vulkan");
const drawing = @import("drawing");
const Model = @import("people").Model;
const Crowd = @import("crowd.zig").Crowd;
const Drawing = drawing.Drawing;
const Shared = @import("bridge").Shared;
const Way = @import("doll.zig").Way;

const Pipelines = drawing.Pipelines("people", .{
    .shadow = Drawing{ .vertex = "dollShadowVertex", .picks_sides = true, .shadow = true },
    .solid = Drawing{ .vertex = "dollVertex", .pixel = "dollPixel", .picks_sides = true },
    .line = Drawing{ .vertex = "dollLineVertex", .pixel = "dollLinePixel", .picks_sides = true },
    .wet = Drawing{ .vertex = "wetVertex", .pixel = "wetPixel", .picks_sides = true, .clear = true },
    .clear = Drawing{ .vertex = "dollVertex", .pixel = "dollClearPixel", .picks_sides = true, .clear = true },
    .skin = Drawing{ .vertex = "fleshVertex", .pixel = "skinPixel", .picks_sides = true },
    .gums = Drawing{ .vertex = "fleshVertex", .pixel = "gumsPixel", .picks_sides = true },
    .teeth = Drawing{ .vertex = "fleshVertex", .pixel = "teethPixel", .picks_sides = true },
    .eye = Drawing{ .vertex = "eyeVertex", .pixel = "eyePixel", .picks_sides = true },
    .lids = Drawing{ .vertex = "fleshVertex", .pixel = "lidsPixel", .picks_sides = true, .clear = true, .writes_depth = false },
    .tears = Drawing{ .vertex = "fleshVertex", .pixel = "tearsPixel", .picks_sides = true, .clear = true, .writes_depth = false },
    .hair = Drawing{ .vertex = "hairVertex", .pixel = "hairPixel", .picks_sides = true, .clear = true, .writes_depth = false },
});

pub const Piece = struct {
    /// Whoever can be shown. They must live as long as this does.
    models: []const Model = &.{},
    /// Its files are still being read. What it is drawn with can already be made ready.
    is_expected: bool = false,
    pipelines: Pipelines = .{},
    /// Nothing before the first picture.
    crowd: ?Crowd = null,

    pub fn isUsed(self: *const Piece, _: *const Shared) bool {
        return self.is_expected or self.models.len > 0;
    }

    pub fn refresh(self: *Piece, workshop: *const drawing.Workshop) !void {
        try self.pipelines.refresh(workshop);
    }

    /// They are the same in every world.
    pub fn change(self: *Piece, _: *vk.Gpu, new: Piece) void {
        self.models = new.models;
    }

    pub fn free(self: *Piece, gpu: *vk.Gpu) void {
        self.pipelines.free(gpu);
        if (self.crowd) |*crowd| crowd.free(gpu);
    }

    pub fn prepare(self: *Piece, shot: *const drawing.Shot) !shaders.At(u32) {
        if (self.crowd == null) self.crowd = try .init(shot.gpa, shot.gpu, shot.bindings, self.models);
        const casts = try self.crowd.?.animate(shot, shot.shared.pieces.people.shown());
        return casts.as(u32);
    }

    pub fn compute(_: *Piece, _: *const drawing.Canvas) void {}

    pub fn draw(self: *const Piece, canvas: *const drawing.Canvas, stage: drawing.Stage) void {
        const crowd = if (self.crowd) |*crowd| crowd else return;
        vk.device.CmdBindIndexBuffer(canvas.commands, crowd.indices.handle, 0, vk.c.VK_INDEX_TYPE_UINT32);
        if (stage == .shadow) {
            vk.use(canvas.commands, self.pipelines.get(.shadow));
            return crowd.drawShadows(canvas);
        }
        for (std.enums.values(Way)) |way| {
            if (way.isClear() != (stage == .clear)) continue;
            vk.use(canvas.commands, self.pipelineOf(way));
            crowd.draw(canvas, way);
        }
    }

    fn pipelineOf(self: *const Piece, way: Way) vk.c.VkPipeline {
        return switch (way) {
            inline else => |one| self.pipelines.get(@field(Pipelines.Way, @tagName(one))),
        };
    }
};
