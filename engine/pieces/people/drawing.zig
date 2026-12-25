//! How people are drawn. drawing.zig in `drawing` says what the renderer asks.
const shaders = @import("shaders");
const vk = @import("vulkan");
const drawing = @import("drawing");
const Model = @import("people").Model;
const Crowd = @import("crowd.zig").Crowd;
const Drawing = drawing.Drawing;
const Shared = @import("bridge").Shared;
const Tissue = @import("people").layout.Toon.Tissue;

const Pipelines = drawing.Pipelines("people", .{
    .shadow = Drawing{ .vertex = "dollShadowVertex", .picks_sides = true, .shadow = true },
    .solid = Drawing{ .vertex = "dollVertex", .pixel = "dollPixel", .picks_sides = true },
    .line = Drawing{ .vertex = "dollLineVertex", .pixel = "dollLinePixel", .picks_sides = true },
    .wet = Drawing{ .vertex = "wetVertex", .pixel = "wetPixel", .picks_sides = true, .clear = true },
    .clear = Drawing{ .vertex = "dollVertex", .pixel = "dollClearPixel", .picks_sides = true, .clear = true },
    .skin = Drawing{ .vertex = "fleshVertex", .pixel = "skinPixel", .picks_sides = true },
    .cloth = Drawing{ .vertex = "clothVertex", .pixel = "clothPixel", .picks_sides = true },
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
    /// So many scans of maps and shapes come before those that people name.
    scans_before: usize = 0,
    pipelines: Pipelines = .{},
    /// Nothing before the first picture.
    crowd: ?Crowd = null,

    pub fn isUsed(self: *const Piece, _: *const Shared) bool {
        return self.models.len > 0;
    }

    pub fn refresh(self: *Piece, workshop: *const drawing.Workshop) !void {
        try self.pipelines.refresh(workshop);
    }

    pub fn free(self: *Piece, gpu: *vk.Gpu) void {
        self.pipelines.free(gpu);
        if (self.crowd) |*crowd| crowd.free(gpu);
    }

    pub fn prepare(self: *Piece, shot: *const drawing.Shot) !shaders.At(u32) {
        if (self.crowd == null) self.crowd = try .init(shot.gpa, shot.gpu, shot.bindings, self.models, self.scans_before);
        const casts = try self.crowd.?.animate(shot, shot.shared.pieces.people.shown());
        return casts.as(u32);
    }

    pub fn compute(_: *Piece, _: *const drawing.Canvas) void {}

    pub fn draw(self: *const Piece, canvas: *const drawing.Canvas, stage: drawing.Stage) void {
        const crowd = if (self.crowd) |*crowd| crowd else return;
        switch (stage) {
            .shadow => {
                vk.use(canvas.commands, self.pipelines.get(.shadow));
                crowd.draw(canvas, .shadow);
            },
            .solid => {
                vk.use(canvas.commands, self.pipelines.get(.solid));
                crowd.draw(canvas, .solid);
                inline for (.{ .cloth, .skin, .gums, .teeth, .eye }) |tissue| self.drawTissue(crowd, canvas, tissue);
                vk.use(canvas.commands, self.pipelines.get(.line));
                crowd.draw(canvas, .line);
            },
            .clear => {
                vk.use(canvas.commands, self.pipelines.get(.wet));
                crowd.drawWet(canvas);
                vk.use(canvas.commands, self.pipelines.get(.clear));
                crowd.draw(canvas, .clear);
                // From the inside out, because each one lies over the one before it.
                inline for (.{ .lids, .tears, .hair }) |tissue| self.drawTissue(crowd, canvas, tissue);
            },
        }
    }

    fn drawTissue(self: *const Piece, crowd: *const Crowd, canvas: *const drawing.Canvas, comptime tissue: Tissue) void {
        if (!crowd.shows(tissue)) return;
        vk.use(canvas.commands, self.pipelines.get(@field(Pipelines.Way, @tagName(tissue))));
        crowd.drawTissue(canvas, tissue);
    }
};
