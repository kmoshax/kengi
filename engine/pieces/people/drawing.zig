//! How people are drawn. drawing.zig in `drawing` says what the renderer asks.
const bridge = @import("bridge");
const shaders = @import("shaders");
const vk = @import("vulkan");
const drawing = @import("drawing");
const Model = @import("people").Model;
const Crowd = @import("crowd.zig").Crowd;
const Drawing = drawing.Drawing;
const Shared = bridge.Shared;

const Pipelines = drawing.Pipelines("people", .{
    .shadow = Drawing{ .vertex = "dollShadowVertex", .picks_sides = true, .shadow = true },
    .solid = Drawing{ .vertex = "dollVertex", .pixel = "dollPixel", .picks_sides = true },
    .line = Drawing{ .vertex = "dollLineVertex", .pixel = "dollLinePixel", .picks_sides = true },
    .clear = Drawing{ .vertex = "dollVertex", .pixel = "dollClearPixel", .picks_sides = true, .clear = true },
});

pub const Piece = struct {
    /// Whoever can be shown. They must live as long as this does.
    models: []const Model = &.{},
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
        if (self.crowd == null) self.crowd = try .init(shot.gpa, shot.gpu, shot.bindings, self.models);
        const shared = shot.shared;
        const looks = shared.bodies[0..@min(shared.body_count, bridge.max_bodies)];
        const casts = try self.crowd.?.animate(shot, looks);
        return casts.as(u32);
    }

    pub fn compute(_: *Piece, _: *const drawing.Canvas) void {}

    pub fn draw(self: *const Piece, canvas: *const drawing.Canvas, stage: drawing.Stage) void {
        switch (stage) {
            .shadow => self.drawEveryone(canvas, .shadow),
            .solid => {
                self.drawEveryone(canvas, .solid);
                self.drawEveryone(canvas, .line);
            },
            .clear => self.drawEveryone(canvas, .clear),
        }
    }

    fn drawEveryone(self: *const Piece, canvas: *const drawing.Canvas, way: Pipelines.Way) void {
        const crowd = if (self.crowd) |*crowd| crowd else return;
        vk.use(canvas.commands, self.pipelines.get(way));
        crowd.draw(canvas, switch (way) {
            .shadow => .shadow,
            .solid => .solid,
            .line => .line,
            .clear => .clear,
        });
    }
};
