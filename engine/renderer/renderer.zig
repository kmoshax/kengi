//! Draws one picture: light, shadows, the world, then the finished colours, to a window or to an image.
//! `record` holds the order.
const std = @import("std");
const shaders = @import("shaders");
const scene = @import("scene");
const bridge = @import("bridge");
const vk = @import("vulkan");
const Model = @import("characters").Model;
const noise = @import("noise.zig");
const pipelines = @import("pipelines.zig");
const pass = @import("pass.zig");
const targets = @import("targets.zig");
const view = @import("view.zig");
const Bindings = @import("bindings.zig").Bindings;
const Clock = @import("clock.zig").Clock;
const Computing = pipelines.Computing;
const Drawing = pipelines.Drawing;
const Grid = @import("grid.zig").Grid;
const Land = @import("land.zig").Land;
const Light = @import("light.zig").Light;
const Map = @import("map.zig").Map;
const People = @import("people.zig").People;
const Resolution = @import("resolution.zig").Resolution;
const Targets = targets.Targets;
const Times = @import("clock.zig").Times;
const Turn = @import("turn.zig").Turn;
const Workshop = pipelines.Workshop;
const Camera = bridge.Camera;
const Shared = bridge.Shared;
const c = vk.c;
const device = vk.device;

pub const Part = @import("clock.zig").Part;

/// Pictures the CPU may prepare while the GPU is still drawing. More would only add delay.
const ahead = 2;
/// Boxes that bounced light can see. The level comes first, so this drops players before walls.
const max_traced = 512;
const max_traced_in_map = 64;
/// For this many pictures after a block changed, light is measured faster.
const recent = 90;

const Boxes = pipelines.Pipelines("boxes", .{
    .solid = Drawing{ .vertex = "boxVertex", .pixel = "boxPixel" },
    .shadow = Drawing{ .vertex = "boxShadowVertex", .shadow = true },
});

const Background = pipelines.Pipelines("background", .{
    .sky = Drawing{ .vertex = "skyVertex", .pixel = "skyPixel", .writes_depth = false },
});

const Finish = pipelines.Pipelines("finish", .{
    .air = Computing{ .shader = "air" },
    .glow = Computing{ .shader = "glow" },
    .adapt = Computing{ .shader = "adapt" },
    .finish = Computing{ .shader = "finish" },
});

pub const Settings = struct {
    window: ?*c.SDL_Window = null,
    /// Part of a GPU's name, or empty for the strongest one.
    gpu: []const u8,
    width: u32,
    height: u32,
    vsync: bool = false,
    /// The folder with compiled shaders.
    shaders: []const u8,
    /// Characters and the map must live as long as the renderer.
    models: []const Model,
    map: ?scene.Map,
};

/// Smooth edges and sharp shadows cost most, so a GPU inside the CPU gets less of both.
const Quality = struct {
    samples: u32,
    shadow_size: u32,

    fn of(gpu: vk.Gpu) Quality {
        return if (gpu.strong) .{ .samples = 4, .shadow_size = 4096 } else .{ .samples = 2, .shadow_size = 2048 };
    }
};

pub const Renderer = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    gpu: vk.Gpu,
    /// The folder with compiled shaders.
    shaders: []const u8,
    window: ?vk.Window,
    quality: Quality,
    turns: [ahead]Turn,
    /// How many pictures were drawn, and when the last one was.
    count: u64 = 0,
    drawn_at: f32 = 0,

    bindings: Bindings,
    boxes: Boxes,
    background: Background,
    finish: Finish,
    shadow: vk.Image,
    targets: Targets,
    /// How bright the picture is made, and since when.
    adapted: vk.Buffer(f32),

    map: ?Map = null,
    land: ?Land = null,
    people: People,
    light: Light,

    resolution: Resolution = .{},
    drawn: [2]u32 = .{ 0, 0 },
    /// Of the newest finished picture.
    times: Times = .{},

    pub fn init(gpa: std.mem.Allocator, io: std.Io, settings: Settings) !Renderer {
        var gpu: vk.Gpu = try .init(settings.window, settings.gpu);
        const quality: Quality = .of(gpu);
        var turns: [ahead]Turn = undefined;
        for (&turns) |*turn| turn.* = try .init(&gpu);

        var bindings: Bindings = try .init(&gpu);
        // It must come first, because the shaders look for it at picture 0.
        try addNoise(gpa, &gpu, &bindings);
        const shadow = try targets.shadowMap(&gpu, quality.shadow_size);
        const images: Targets = try .init(&gpu, settings.width, settings.height, quality.samples);
        images.bind(&gpu, &bindings, shadow);
        const adapted: vk.Buffer(f32) = try .init(&gpu, 2, .gpu);
        @memset(adapted.items, 0);

        const shop: Workshop = .{
            .gpa = gpa,
            .io = io,
            .folder = settings.shaders,
            .gpu = &gpu,
            .layout = bindings.layout,
            .samples = quality.samples,
        };

        return .{
            .gpa = gpa,
            .io = io,
            .shaders = settings.shaders,
            .window = if (settings.window) |sdl| .{ .sdl = sdl, .vsync = settings.vsync } else null,
            .quality = quality,
            .turns = turns,
            .boxes = try .init(&shop),
            .background = try .init(&shop),
            .finish = try .init(&shop),
            .shadow = shadow,
            .targets = images,
            .adapted = adapted,
            .map = if (settings.map) |map| try .init(&shop, map) else null,
            .people = try .init(&shop, &bindings, settings.models),
            .light = try .init(&shop),
            .bindings = bindings,
            .gpu = gpu,
        };
    }

    pub fn deinit(self: *Renderer) void {
        const gpu = &self.gpu;
        gpu.waitUntilIdle();
        if (self.window) |*window| window.free(gpu);
        if (self.land) |*land| land.free(gpu);
        if (self.map) |map| map.free(gpu);
        self.people.free(gpu);
        self.light.free(gpu);
        self.adapted.free(gpu);
        self.targets.free(gpu);
        self.shadow.free(gpu);
        self.boxes.free(gpu);
        self.background.free(gpu);
        self.finish.free(gpu);
        self.bindings.free(self.gpa, gpu);
        for (self.turns) |turn| turn.free(gpu);
        gpu.deinit();
    }

    fn workshop(self: *Renderer) Workshop {
        return .{
            .gpa = self.gpa,
            .io = self.io,
            .folder = self.shaders,
            .gpu = &self.gpu,
            .layout = self.bindings.layout,
            .samples = self.quality.samples,
        };
    }

    /// Takes over the shaders that were compiled since the last picture.
    pub fn refreshShaders(self: *Renderer) void {
        const shop = self.workshop();
        self.boxes.refresh(&shop);
        self.background.refresh(&shop);
        self.finish.refresh(&shop);
        self.light.pipelines.refresh(&shop);
        self.people.pipelines.refresh(&shop);
        if (self.map) |*map| map.pipelines.refresh(&shop);
        if (self.land) |*land| land.pipelines.refresh(&shop);
    }

    fn resize(self: *Renderer, width: u32, height: u32) !void {
        if (width == self.targets.width and height == self.targets.height) return;
        self.gpu.waitUntilIdle();
        const new: Targets = try .init(&self.gpu, width, height, self.quality.samples);
        self.targets.free(&self.gpu);
        self.targets = new;
        self.targets.bind(&self.gpu, &self.bindings, self.shadow);
    }

    /// Draws what the game put into `shared`.
    pub fn draw(self: *Renderer, camera: Camera, shared: *Shared, time: f32) !void {
        const gpu = &self.gpu;
        if (self.window) |*window| {
            if (window.old) try window.make(gpu);
            const is_hidden = window.chain == null;
            if (is_hidden) return;
            try self.resize(window.width, window.height);
        }

        const turn = &self.turns[self.count % ahead];
        try turn.wait(gpu);
        const target = if (self.window) |*window| try window.next(gpu, turn.acquired) orelse return else 0;
        if (turn.used) self.takeTimes(turn.clock);
        try turn.start(gpu);
        self.count += 1;

        const boxes = shared.boxes[0..@min(shared.box_count, bridge.max_boxes)];
        @memcpy(turn.boxes.items[0..boxes.len], boxes);
        const frame = try self.describe(turn, camera, shared, boxes, time);
        turn.frame.items[0] = frame;
        const bodies = shared.bodies[0..@min(shared.body_count, bridge.max_bodies)];
        try self.people.animate(turn.cast, bodies, camera.position, time - self.drawn_at, self.count);
        self.drawn_at = time;

        const commands = try turn.list.begin(gpu);
        self.record(commands, turn, &frame, @intCast(boxes.len));
        if (self.window) |*window| window.copy(commands, self.targets.screen, target);
        turn.clock.finish(commands, .finish);
        try turn.list.end();

        const window = if (self.window) |*window| window else return gpu.submit(commands, .{ .done = turn.done });
        try gpu.submit(commands, .{ .after = turn.acquired, .before = window.ready[target], .done = turn.done });
        try window.show(gpu, target);
    }

    fn takeTimes(self: *Renderer, clock: Clock) void {
        self.times = clock.read(&self.gpu) orelse return;
        self.resolution.follow(self.times.total, self.count);
    }

    /// Everything the shaders need to know about this picture.
    fn describe(self: *Renderer, turn: *Turn, camera: Camera, shared: *Shared, boxes: []const shaders.Box, time: f32) !shaders.Frame {
        const strong = self.gpu.strong;
        const level = boxes[0..@min(shared.level_count, boxes.len)];
        const has_blocks = shared.grid[0] > 0;
        if (self.land == null and has_blocks) self.land = try .init(&self.workshop(), shared);
        if (self.land) |*land| try land.update(shared, self.count);
        self.light.moveTo(&self.gpu, self.gridFor(shared, level));

        const shape = @as(f32, @floatFromInt(self.targets.width)) / @as(f32, @floatFromInt(self.targets.height));
        var frame = view.look(camera, shape, shared.sky, self.quality.shadow_size, time);
        self.drawn = self.resolution.of(self.targets.width, self.targets.height);
        frame.strong = @intFromBool(strong);
        frame.tick = @truncate(self.count);
        frame.drawn = self.drawn;
        frame.adapted = self.adapted.address;
        frame.boxes = turn.boxes.address;
        describePanels(&frame, turn, shared.panels[0..@min(shared.panel_count, bridge.max_panels)]);

        const most_traced: usize = if (self.map == null) max_traced else max_traced_in_map;
        frame.level = @intCast(@min(level.len, max_traced));
        frame.traced = @intCast(@min(if (strong) boxes.len else level.len, most_traced));

        const world: Light.World = if (self.land != null) .blocks else if (self.map != null) .map else .boxes;
        const just_changed = if (self.land) |*land| self.count - land.changed < recent else false;
        self.light.describe(&frame, world, just_changed, strong);
        if (self.map) |*map| map.describe(&frame);
        if (self.land) |*land| {
            land.describe(&frame);
            frame.lamps = turn.lamps.address;
            frame.lamp_count = land.nearLamps(camera.position, turn.lamps.items);
            frame.window = self.light.grid.firstNear(camera.position, frame.size);
        }
        return frame;
    }

    fn describePanels(frame: *shaders.Frame, turn: *Turn, panels: []const shaders.Panel) void {
        @memcpy(turn.panels.items[0..panels.len], panels);
        frame.panels = turn.panels.address;
        frame.panel_count = @intCast(panels.len);
        for (panels) |panel| frame.panel_top = @max(frame.panel_top, panel.center[1] + panel.size[1] * 0.5);
    }

    fn gridFor(self: *const Renderer, shared: *Shared, level: []const shaders.Box) Grid {
        if (self.land != null) return .aroundEye(shared.blocks().corner(), self.gpu.strong);
        if (self.map) |map| return map.grid;
        const number = std.hash.Wyhash.hash(0, std.mem.sliceAsBytes(level));
        return if (number == self.light.grid.level) self.light.grid else .overBoxes(level, number);
    }

    /// Tells the GPU what to draw, in this order.
    fn record(self: *Renderer, commands: c.VkCommandBuffer, turn: *const Turn, frame: *const shaders.Frame, box_count: u32) void {
        const clock = turn.clock;
        clock.start(commands);
        self.bindings.bind(commands);
        self.bindings.push(commands, .{ .frame = turn.frame.address });

        vk.compute(commands, self.light.pipelines.get(.measure), groups(frame.updates, 16), 1);
        clock.finish(commands, .light);

        vk.discard(commands, self.shadow);
        self.targets.discard(commands);
        pass.beginShadows(commands, self.shadow);
        self.drawShadows(commands, turn, frame, box_count);
        pass.end(commands, &.{self.shadow});
        clock.finish(commands, .shadows);

        pass.beginWorld(commands, &self.targets, self.drawn);
        self.drawWorld(commands, turn, frame, box_count);
        pass.end(commands, &.{ self.targets.hdr, self.targets.far });
        clock.finish(commands, .world);

        self.finishPicture(commands, turn);
    }

    fn drawShadows(self: *Renderer, commands: c.VkCommandBuffer, turn: *const Turn, frame: *const shaders.Frame, box_count: u32) void {
        drawBoxes(commands, self.boxes.get(.shadow), box_count);
        if (self.map) |*map| map.draw(commands, .shadow);
        if (self.land) |*land| land.draw(commands, frame, .shadow);
        self.people.draw(commands, &self.bindings, turn.frame.address, .shadow);
    }

    fn drawWorld(self: *Renderer, commands: c.VkCommandBuffer, turn: *const Turn, frame: *const shaders.Frame, box_count: u32) void {
        const at = turn.frame.address;
        drawBoxes(commands, self.boxes.get(.solid), box_count);
        if (self.map) |*map| map.draw(commands, .solid);
        if (self.land) |*land| land.draw(commands, frame, .solid);
        self.people.draw(commands, &self.bindings, at, .solid);
        self.people.draw(commands, &self.bindings, at, .line);

        vk.use(commands, self.background.get(.sky));
        device.CmdDraw(commands, 3, 1, 0, 0);

        self.people.draw(commands, &self.bindings, at, .clear);
        if (self.land) |*land| land.draw(commands, frame, .clear);
    }

    /// The shader makes the three sides of each box that the eye can see.
    fn drawBoxes(commands: c.VkCommandBuffer, pipeline: c.VkPipeline, count: u32) void {
        const corners = 3 * 6;
        vk.use(commands, pipeline);
        device.CmdDraw(commands, corners, count, 0, 0);
    }

    /// From light to the colours of the screen.
    fn finishPicture(self: *Renderer, commands: c.VkCommandBuffer, turn: *const Turn) void {
        const at = turn.frame.address;
        self.bindings.push(commands, .{ .frame = at });
        if (self.gpu.strong) vk.compute(commands, self.finish.get(.air), self.drawn[0] / 16 + 1, self.drawn[1] / 16 + 1);
        for (self.targets.glow, 0..) |image, level| {
            self.bindings.push(commands, .{ .frame = at, .glow_level = @intCast(level) });
            vk.compute(commands, self.finish.get(.glow), groups(image.width, 8), groups(image.height, 8));
        }
        vk.compute(commands, self.finish.get(.adapt), 1, 1);
        vk.compute(commands, self.finish.get(.finish), groups(self.targets.width, 8), groups(self.targets.height, 8));
        vk.finishWriting(commands, self.targets.screen);
    }

    /// Reads back the newest picture as rows of red, green, blue, alpha. The caller frees it.
    pub fn picture(self: *Renderer, gpa: std.mem.Allocator) ![]u8 {
        const size = @as(usize, self.targets.width) * self.targets.height * 4;
        const pixels: vk.Buffer(u8) = try .init(&self.gpu, size, .cpu);
        defer pixels.free(&self.gpu);

        const commands = try self.gpu.beginAlone();
        copyToCpu(commands, self.targets.screen, pixels.handle);
        try self.gpu.runAlone();
        return gpa.dupe(u8, pixels.items);
    }
};

/// How many groups a compute shader runs in, when each does `size`.
fn groups(amount: u32, size: u32) u32 {
    return (amount + size - 1) / size;
}

fn addNoise(gpa: std.mem.Allocator, gpu: *vk.Gpu, bindings: *Bindings) !void {
    const pixels = try gpa.alloc(u8, noise.max_bytes);
    defer gpa.free(pixels);
    const made = try noise.make(gpa, pixels);
    try bindings.addPicture(gpa, gpu, .{
        .width = noise.size,
        .height = noise.size,
        .levels = made.levels,
        .format = .gray,
        .bytes = pixels[0..made.bytes],
    });
}

fn copyToCpu(commands: c.VkCommandBuffer, from: vk.Image, to: c.VkBuffer) void {
    const region = c.VkBufferImageCopy2{
        .sType = c.VK_STRUCTURE_TYPE_BUFFER_IMAGE_COPY_2,
        .imageSubresource = .{ .aspectMask = c.VK_IMAGE_ASPECT_COLOR_BIT, .layerCount = 1 },
        .imageExtent = .{ .width = from.width, .height = from.height, .depth = 1 },
    };
    device.CmdCopyImageToBuffer2(commands, &.{
        .sType = c.VK_STRUCTURE_TYPE_COPY_IMAGE_TO_BUFFER_INFO_2,
        .srcImage = from.handle,
        .srcImageLayout = vk.general,
        .dstBuffer = to,
        .regionCount = 1,
        .pRegions = &region,
    });

    const visible = c.VkMemoryBarrier2{
        .sType = c.VK_STRUCTURE_TYPE_MEMORY_BARRIER_2,
        .srcStageMask = c.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT,
        .srcAccessMask = c.VK_ACCESS_2_MEMORY_WRITE_BIT,
        .dstStageMask = c.VK_PIPELINE_STAGE_2_HOST_BIT,
        .dstAccessMask = c.VK_ACCESS_2_HOST_READ_BIT,
    };
    device.CmdPipelineBarrier2(commands, &.{
        .sType = c.VK_STRUCTURE_TYPE_DEPENDENCY_INFO,
        .memoryBarrierCount = 1,
        .pMemoryBarriers = &visible,
    });
}
