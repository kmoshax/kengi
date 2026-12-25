//! How a map is drawn, and what it does to the light. drawing.zig in `drawing` says what the renderer asks.
const shaders = @import("shaders");
const scene = @import("scene");
const vk = @import("vulkan");
const drawing = @import("drawing");
const layout = @import("map").layout;
const Shared = @import("bridge").Shared;
const Mesh = @import("mesh.zig").Mesh;
const Computing = drawing.Computing;
const Drawing = drawing.Drawing;

/// Rays through many triangles are slow, so only so many boxes are asked as well. The level comes first, which drops players
/// before walls.
const most_boxes = 64;

const Pipelines = drawing.Pipelines("map", .{
    .look = Computing{ .shader = "lookAround" },
    .shadow = Drawing{ .vertex = "meshShadowVertex", .shadow = true },
    .depth = Drawing{ .vertex = "meshVertex" },
    .solid = Drawing{ .vertex = "meshVertex", .pixel = "meshPixel" },
    .holes = Drawing{ .vertex = "meshVertex", .pixel = "holePixel" },
    .clear = Drawing{ .vertex = "meshVertex", .pixel = "clearPixel", .clear = true },
    .shadow_of_holes = Drawing{ .vertex = "holeShadowVertex", .pixel = "holeShadowPixel", .shadow = true },
});

pub const Piece = struct {
    /// Nothing when the game has no map. It must live as long as this does.
    file: ?scene.Map = null,
    pipelines: Pipelines = .{},
    /// Nothing before the first picture.
    mesh: ?Mesh = null,
    /// Where its lamps are among all others.
    first_lamp: u32 = 0,
    lamps_have_looked: bool = false,

    pub fn isUsed(self: *const Piece, _: *const Shared) bool {
        return self.file != null;
    }

    pub fn refresh(self: *Piece, workshop: *const drawing.Workshop) !void {
        try self.pipelines.refresh(workshop);
    }

    pub fn free(self: *Piece, gpu: *vk.Gpu) void {
        self.pipelines.free(gpu);
        if (self.mesh) |mesh| mesh.free(gpu);
    }

    pub fn prepare(self: *Piece, shot: *const drawing.Shot) !shaders.At(u32) {
        if (self.mesh == null) self.mesh = try .init(shot.gpa, shot.gpu, self.file.?, shot.scans);
        const mesh = &self.mesh.?;

        const strong = shot.gpu.strong;
        shot.measure(.still(mesh.grid, if (strong) 192 else 48, strong));
        shot.frame.traced = @min(shot.frame.traced, most_boxes);
        self.first_lamp = try shot.lamps.add(mesh.lamps);

        const here = shot.room.take(layout.Map, 1) orelse return error.NoRoom;
        here.items[0] = mesh.describe();
        return here.address.as(u32);
    }

    /// Before the first picture every lamp looks around. It never has to again, because nothing in a map moves.
    pub fn compute(self: *Piece, canvas: *const drawing.Canvas) void {
        if (self.lamps_have_looked) return;
        canvas.say(self.first_lamp, .{ 0, 0 });
        vk.compute(canvas.commands, self.pipelines.get(.look), shaders.sight_size * shaders.sight_size / 4 / 64, @intCast(self.mesh.?.lamps.len));
        self.lamps_have_looked = true;
    }

    pub fn draw(self: *const Piece, canvas: *const drawing.Canvas, stage: drawing.Stage) void {
        const mesh = if (self.mesh) |*mesh| mesh else return;
        switch (stage) {
            .shadow => {
                vk.use(canvas.commands, self.pipelines.get(.shadow));
                mesh.draw(canvas.commands, .whole);
                vk.use(canvas.commands, self.pipelines.get(.shadow_of_holes));
                mesh.draw(canvas.commands, .with_holes);
            },
            .solid => {
                // Depth first, so the costly part runs only for what can be seen.
                vk.use(canvas.commands, self.pipelines.get(.depth));
                mesh.draw(canvas.commands, .whole);
                vk.use(canvas.commands, self.pipelines.get(.solid));
                mesh.draw(canvas.commands, .whole);
                vk.use(canvas.commands, self.pipelines.get(.holes));
                mesh.draw(canvas.commands, .with_holes);
            },
            .clear => {
                vk.use(canvas.commands, self.pipelines.get(.clear));
                mesh.draw(canvas.commands, .clear);
            },
        }
    }
};
