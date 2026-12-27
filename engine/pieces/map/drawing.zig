//! How a map is drawn, and what it does to the light. drawing.zig in `drawing` says what the renderer asks.
const std = @import("std");
const shaders = @import("shaders");
const scene = @import("scene");
const vk = @import("vulkan");
const drawing = @import("drawing");
const layout = @import("map").layout;
const Shared = @import("bridge").Shared;
const max_scans = @import("bridge").max_scans;
const Mesh = @import("mesh.zig").Mesh;
const Cut = @import("map_cutting").Cut;
const Way = @import("map_cutting").Way;
const Computing = drawing.Computing;
const Drawing = drawing.Drawing;
const Range = drawing.Things.Range;

/// Rays through many triangles are slow, so only so many boxes are asked as well. The level comes first, which drops players
/// before walls.
const most_boxes = 64;

const Pipelines = drawing.Pipelines("map", .{
    .look = Computing{ .shader = "lookAround" },
    .shadow = Drawing{ .vertex = "meshShadowVertex", .shadow = true },
    .depth = Drawing{ .vertex = "meshVertex" },
    .solid = Drawing{ .vertex = "meshVertex", .pixel = "meshPixel", .shines = true },
    .holes = Drawing{ .vertex = "meshVertex", .pixel = "holePixel", .shines = true },
    .clear = Drawing{ .vertex = "meshVertex", .pixel = "clearPixel", .clear = true },
    .shadow_of_holes = Drawing{ .vertex = "holeShadowVertex", .pixel = "holeShadowPixel", .shadow = true },
});

/// A map as the file has it, and cut into what the GPU draws.
pub const File = struct { map: scene.Map, cut: Cut };

pub const Piece = struct {
    /// Nothing when the game has no map. It must live as long as this does.
    file: ?File = null,
    /// So many scans of shapes and people come before those that the map names.
    scans_before: usize = 0,
    /// Its files are still being read. What it is drawn with can already be made ready.
    is_expected: bool = false,
    pipelines: Pipelines = .{},
    /// Nothing before the first picture.
    mesh: ?Mesh = null,
    /// What this picture may show of it, for each way of drawing.
    things: std.EnumArray(Way, Range) = .initFill(.{}),
    /// Where its lamps are among all others.
    first_lamp: u32 = 0,
    lamps_have_looked: bool = false,

    pub fn isUsed(self: *const Piece, _: *const Shared) bool {
        return self.is_expected or self.file != null;
    }

    pub fn refresh(self: *Piece, workshop: *const drawing.Workshop) !void {
        try self.pipelines.refresh(workshop);
    }

    /// Everything else is the same in every world.
    pub fn change(self: *Piece, gpu: *vk.Gpu, new: Piece) void {
        if (self.mesh) |mesh| mesh.free(gpu);
        self.* = .{ .file = new.file, .scans_before = new.scans_before, .pipelines = self.pipelines };
    }

    pub fn free(self: *Piece, gpu: *vk.Gpu) void {
        self.pipelines.free(gpu);
        if (self.mesh) |mesh| mesh.free(gpu);
    }

    pub fn prepare(self: *Piece, shot: *const drawing.Shot) !shaders.At(u32) {
        if (self.mesh == null) self.mesh = try self.meshOf(shot.gpa, shot.gpu, self.file.?);
        const mesh = &self.mesh.?;

        const strong = shot.gpu.strong;
        const is_large = mesh.shown.tiles.len > 0;
        shot.measure(if (is_large) .around(shot.frame.eye, 0, strong) else .still(mesh.grid, shot.frame.eye, if (strong) 192 else 48, strong));
        shot.frame.traced = @min(shot.frame.traced, most_boxes);
        const chosen = try mesh.shown.choose(shot.things.gpa, shot.frame, &shot.things.list);
        for (std.enums.values(Way)) |way| {
            const range = chosen.get(way);
            self.things.set(way, try shot.things.together(range.first, range.count, if (way == .clear) .clear else .solid));
        }
        self.first_lamp = try shot.lamps.add(mesh.lamps);

        const here = shot.room.take(layout.Map, 1) orelse return error.NoRoom;
        here.items[0] = mesh.describe();
        return here.address.as(u32);
    }

    /// The renderer lists the scans of the world after all that a game could name.
    fn meshOf(self: *const Piece, gpa: std.mem.Allocator, gpu: *vk.Gpu, file: File) !Mesh {
        const materials = try gpa.dupe(shaders.Material, file.map.list(.material));
        defer gpa.free(materials);
        for (materials) |*material| {
            const kind = @backingInt(material.kind);
            if (kind >= shaders.first_scan) material.kind = @fromBackingInt(@intCast(kind + max_scans + self.scans_before));
        }
        return .init(gpa, gpu, file.cut, materials, file.map.list(.lamps));
    }

    /// Before the first picture every lamp looks around. It never has to again, because nothing in a map moves.
    pub fn compute(self: *Piece, canvas: *const drawing.Canvas) void {
        if (self.lamps_have_looked) return;
        canvas.say(self.first_lamp, .{ 0, 0 });
        vk.compute(canvas.commands, self.pipelines.get(.look), shaders.sight_size * shaders.sight_size / 64, @intCast(self.mesh.?.lamps.len));
        self.lamps_have_looked = true;
    }

    pub fn draw(self: *const Piece, canvas: *const drawing.Canvas, stage: drawing.Stage) void {
        const mesh = if (self.mesh) |*mesh| mesh else return;
        vk.device.CmdBindIndexBuffer(canvas.commands, mesh.indices.handle, 0, vk.c.VK_INDEX_TYPE_UINT32);
        switch (stage) {
            .shadow => {
                vk.use(canvas.commands, self.pipelines.get(.shadow));
                canvas.draw(self.things.get(.whole));
                vk.use(canvas.commands, self.pipelines.get(.shadow_of_holes));
                canvas.draw(self.things.get(.with_holes));
            },
            .solid, .late => {
                // Depth first, so the costly part runs only for what can be seen.
                vk.use(canvas.commands, self.pipelines.get(.depth));
                canvas.draw(self.things.get(.whole));
                vk.use(canvas.commands, self.pipelines.get(.solid));
                canvas.draw(self.things.get(.whole));
                vk.use(canvas.commands, self.pipelines.get(.holes));
                canvas.draw(self.things.get(.with_holes));
            },
            .shadow_in_front, .stain => {},
            .clear => {
                vk.use(canvas.commands, self.pipelines.get(.clear));
                canvas.draw(self.things.get(.clear));
            },
        }
    }
};
