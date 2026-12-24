//! Draws one picture: light, shadows, the world, then the finished colours, to a window or to an image.
//! `record` holds the order.
const std = @import("std");
const gpu = @import("shaders");
const pack = @import("scene");
const memory = @import("bridge");
const vk = @import("vulkan");
const noise = @import("noise.zig");
const view = @import("view.zig");
const people = @import("people.zig");
const pipelines = @import("pipelines.zig");
const max_lamps = @import("land.zig").max_lamps;
const Bindings = @import("bindings.zig").Bindings;
const Window = @import("vulkan").Window;
const Model = @import("characters").Model;
const Map = @import("map.zig").Map;
const Land = @import("land.zig").Land;
const Grid = view.Grid;
const Pipelines = pipelines.Pipelines;
const Shared = memory.Shared;
const Camera = memory.Camera;
const c = vk.c;
const dev = &vk.dev;

const screen_format = c.VK_FORMAT_R8G8B8A8_UNORM;
/// Frames the CPU may prepare while the GPU is still drawing. More would only add delay.
const ahead = 2;
/// What the GPU is timed on, in the order it is drawn.
pub const parts = [_][]const u8{ "light", "shadows", "world", "finish" };
const marks: u32 = parts.len + 1;
/// Boxes that bounced light can see. The level comes first, so this drops players before walls.
const max_traced = 512;
/// For this many pictures after a block changed, light is measured faster.
const recent = 90;

/// What belongs to one picture while the GPU may still be drawing it.
const Turn = struct {
    pool: c.VkCommandPool,
    cmd: c.VkCommandBuffer,
    done: c.VkFence,
    acquired: c.VkSemaphore,
    used: bool = false,

    frame: vk.Buffer(gpu.Frame),
    boxes: vk.Buffer(gpu.Box),
    panels: vk.Buffer(gpu.Panel),
    /// The nearest ones in a world of blocks.
    lamps: vk.Buffer(gpu.Lamp),
    /// Bones and faces.
    cast: vk.Buffer(u8),

    fn init(g: *vk.Gpu) !Turn {
        const pool, const cmd = try g.commands();
        var done: c.VkFence = null;
        try vk.check(dev.CreateFence(g.device, &.{ .sType = c.VK_STRUCTURE_TYPE_FENCE_CREATE_INFO, .flags = c.VK_FENCE_CREATE_SIGNALED_BIT }, null, &done));
        return .{
            .pool = pool,
            .cmd = cmd,
            .done = done,
            .acquired = try g.semaphore(),
            .frame = try g.buffer(gpu.Frame, 1, false),
            .boxes = try g.buffer(gpu.Box, memory.max_boxes, false),
            .panels = try g.buffer(gpu.Panel, memory.max_panels, false),
            .lamps = try g.buffer(gpu.Lamp, max_lamps, false),
            .cast = try g.buffer(u8, people.bytes, false),
        };
    }

    fn free(self: Turn, g: *vk.Gpu) void {
        dev.DestroyCommandPool(g.device, self.pool, null);
        dev.DestroyFence(g.device, self.done, null);
        dev.DestroySemaphore(g.device, self.acquired, null);
        inline for (.{ self.frame, self.boxes, self.panels, self.lamps, self.cast }) |b| g.freeBuffer(b);
    }
};

pub const Renderer = struct {
    gpa: std.mem.Allocator,
    gpu: vk.Gpu,
    window: ?Window,
    turns: [ahead]Turn,
    /// How many pictures were drawn.
    count: u64 = 0,
    drawn_at: f32 = 0,
    /// Smooth edges and sharp shadows cost most, so a GPU inside the CPU gets less of both.
    samples: u32 = 2,
    shadow_size: u32 = 2048,

    bindings: Bindings,
    pipelines: Pipelines = .{},

    // What there is to draw.
    map: ?Map = null,
    land: ?Land = null,
    people: people.People,

    // Bounced light, and how bright the picture is made.
    probes: vk.Buffer(gpu.Probe),
    adapted: vk.Buffer(f32),
    grid: Grid = .{},
    next_probe: u32 = 0,

    shadow: vk.Image,
    color: vk.Image = undefined,
    depth: vk.Image = undefined,
    /// How far away everything is, one sample for each pixel.
    far: vk.Image = undefined,
    /// Contact shading and sunlight in the air, at half size. Then what shines, each a quarter the size of the last.
    air: vk.Image = undefined,
    glow: [3]vk.Image = undefined,
    hdr: vk.Image = undefined,
    screen: vk.Image = undefined,
    width: u32 = 0,
    height: u32 = 0,

    clocks: c.VkQueryPool,
    /// How large the world is drawn compared to the screen. Goes down by itself when the GPU cannot keep up.
    scale: f32 = 1,
    /// Never draw smaller, to compare measurements.
    steady: bool = false,
    drawn: [2]u32 = .{ 0, 0 },
    smooth_ms: f32 = 0,
    /// Time the GPU spent on the newest finished frame.
    gpu_ms: f32 = 0,
    part_ms: [parts.len]f32 = @splat(0),

    pub const Settings = struct {
        window: ?*c.SDL_Window = null,
        /// Part of a GPU's name, or empty for the strongest one.
        gpu: []const u8,
        width: u32,
        height: u32,
        vsync: bool = false,
        /// Characters and the map must live as long as the renderer.
        models: []const Model,
        map: ?pack.Map,
    };

    pub fn init(gpa: std.mem.Allocator, o: Settings, shaders: []align(4) const u8) !Renderer {
        var r: Renderer = undefined;
        r = .{
            .gpa = gpa,
            .gpu = try .init(o.window, o.gpu),
            .window = if (o.window) |w| .{ .sdl = w, .vsync = o.vsync } else null,
            .turns = undefined,
            .bindings = undefined,
            .people = undefined,
            .shadow = undefined,
            .probes = undefined,
            .adapted = undefined,
            .clocks = null,
        };
        const g = &r.gpu;
        if (g.strong) {
            r.samples = 4;
            r.shadow_size = 4096;
        }
        for (&r.turns) |*t| t.* = try .init(g);
        try vk.check(dev.CreateQueryPool(g.device, &.{
            .sType = c.VK_STRUCTURE_TYPE_QUERY_POOL_CREATE_INFO,
            .queryType = c.VK_QUERY_TYPE_TIMESTAMP,
            .queryCount = ahead * marks,
        }, null, &r.clocks));
        r.probes = try g.buffer(gpu.Probe, view.max_probes, false);
        r.adapted = try g.buffer(f32, 2, false);
        @memset(r.adapted.items, 0);
        r.shadow = try g.image(r.shadow_size, r.shadow_size, pipelines.depth_format, c.VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT | c.VK_IMAGE_USAGE_SAMPLED_BIT, 1);
        r.bindings = try .init(g);
        try r.addNoise();
        try r.setShaders(shaders);
        try r.resize(o.width, o.height);
        if (o.map) |m| r.map = try .init(gpa, g, m);
        r.people = try .init(gpa, g, &r.bindings, o.models);
        return r;
    }

    pub fn deinit(self: *Renderer) void {
        const g = &self.gpu;
        _ = dev.DeviceWaitIdle(g.device);
        if (self.window) |*w| w.free(g);
        self.freeTargets();
        g.freeImage(self.shadow);
        if (self.land) |*l| l.free(g);
        if (self.map) |m| m.free(g);
        self.people.free(g);
        g.freeBuffer(self.probes);
        g.freeBuffer(self.adapted);
        self.pipelines.free(g.device);
        self.bindings.free(self.gpa, g);
        dev.DestroyQueryPool(g.device, self.clocks, null);
        for (self.turns) |t| t.free(g);
        g.deinit();
    }

    /// Must come first, because the shaders look for it at picture 0.
    fn addNoise(self: *Renderer) !void {
        const bytes = try self.gpa.alloc(u8, noise.bytes);
        defer self.gpa.free(bytes);
        const made = try noise.make(self.gpa, bytes);
        try self.bindings.addPicture(self.gpa, &self.gpu, .{
            .width = noise.size,
            .height = noise.size,
            .levels = made.levels,
            .format = .gray,
            .bytes = bytes[0..made.bytes],
        });
    }

    /// Used at the start and whenever a shader file changes. On failure the old shaders stay in use.
    pub fn setShaders(self: *Renderer, code: []align(4) const u8) !void {
        const new: Pipelines = try .init(self.gpu.device, self.bindings.layout, self.samples, code);
        _ = dev.DeviceWaitIdle(self.gpu.device);
        self.pipelines.free(self.gpu.device);
        self.pipelines = new;
    }

    pub fn resize(self: *Renderer, width: u32, height: u32) !void {
        if (width == self.width and height == self.height) return;
        const g = &self.gpu;
        _ = dev.DeviceWaitIdle(g.device);
        if (self.width != 0) self.freeTargets();
        self.width = width;
        self.height = height;
        const attach = c.VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT;
        self.color = try g.image(width, height, pipelines.hdr_format, attach, self.samples);
        self.depth = try g.image(width, height, pipelines.depth_format, c.VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT, self.samples);
        self.hdr = try g.image(width, height, pipelines.hdr_format, attach | c.VK_IMAGE_USAGE_SAMPLED_BIT, 1);
        self.far = try g.image(width, height, pipelines.depth_format, c.VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT | c.VK_IMAGE_USAGE_SAMPLED_BIT, 1);
        const both = c.VK_IMAGE_USAGE_STORAGE_BIT | c.VK_IMAGE_USAGE_SAMPLED_BIT;
        const fine = c.VK_FORMAT_R16G16B16A16_SFLOAT;
        self.air = try g.image((width + 1) / 2, (height + 1) / 2, fine, both, 1);
        for (&self.glow, [_]u32{ 4, 16, 64 }) |*i, by| i.* = try g.image((width + by - 1) / by, (height + by - 1) / by, fine, both, 1);
        self.screen = try g.image(width, height, screen_format, c.VK_IMAGE_USAGE_STORAGE_BIT | c.VK_IMAGE_USAGE_TRANSFER_SRC_BIT, 1);
        self.bindings.setImages(g, .init(.{
            .hdr = self.hdr,
            .shadow_map = self.shadow,
            .depth = self.far,
            .air_read = self.air,
            .glow_read = self.glow[0],
            .glow_wide_read = self.glow[1],
            .glow_widest_read = self.glow[2],
        }), .init(.{
            .screen = self.screen,
            .air_written = self.air,
            .glow_written = self.glow[0],
            .glow_wide_written = self.glow[1],
            .glow_widest_written = self.glow[2],
        }));
    }

    fn freeTargets(self: *Renderer) void {
        for ([_]vk.Image{ self.color, self.depth, self.hdr, self.far, self.air, self.screen } ++ self.glow) |i| self.gpu.freeImage(i);
    }

    // ---- one picture -------------------------------------------------------------------------------------

    /// Draws what the game put into `s`.
    pub fn draw(self: *Renderer, camera: Camera, s: *Shared, time: f32) !void {
        const g = &self.gpu;
        if (self.window) |*w| {
            if (w.old) try w.make(g);
            // It is hidden or has no size.
            if (w.chain == null) return;
            try self.resize(w.width, w.height);
        }
        const t = &self.turns[self.count % ahead];
        const clock: u32 = @intCast(self.count % ahead * marks);
        try vk.check(dev.WaitForFences(g.device, 1, &t.done, 1, std.math.maxInt(u64)));
        const target = if (self.window) |*w| try w.next(g, t.acquired) orelse return else 0;
        if (t.used) self.readClocks(clock);
        try vk.check(dev.ResetFences(g.device, 1, &t.done));
        self.count += 1;
        t.used = true;

        const boxes = s.boxes[0..@min(s.box_count, memory.max_boxes)];
        @memcpy(t.boxes.items[0..boxes.len], boxes);
        const frame = try self.prepare(t, camera, s, boxes, time);
        t.frame.items[0] = frame;
        try self.people.animate(t.cast, s.bodies[0..@min(s.body_count, memory.max_bodies)], camera.position, time - self.drawn_at, self.count);
        self.drawn_at = time;

        try vk.check(dev.ResetCommandPool(g.device, t.pool, 0));
        try vk.check(dev.BeginCommandBuffer(t.cmd, &.{
            .sType = c.VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO,
            .flags = c.VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT,
        }));
        self.record(t, clock, &frame, @intCast(boxes.len));
        if (self.window) |*w| w.copy(t.cmd, self.screen, target);
        self.mark(t.cmd, clock + marks - 1);
        try vk.check(dev.EndCommandBuffer(t.cmd));
        try self.send(t, target);
        if (self.window) |*w| try w.show(g, target);
    }

    /// Everything the shaders need to know about this picture.
    fn prepare(self: *Renderer, t: *Turn, camera: Camera, s: *Shared, boxes: []const gpu.Box, time: f32) !gpu.Frame {
        const strong = self.gpu.strong;
        const level = boxes[0..@min(s.level_count, boxes.len)];
        if (self.land == null and s.grid[0] > 0) self.land = try .init(self.gpa, &self.gpu, s);
        if (self.land) |*l| try l.update(s, self.count);
        self.placeProbes(s, level);

        var frame = view.look(camera, @as(f32, @floatFromInt(self.width)) / @as(f32, @floatFromInt(self.height)), s.sky, self.shadow_size, time);
        frame.strong = @intFromBool(strong);
        frame.tick = @truncate(self.count);
        frame.boxes = t.boxes.address;
        frame.adapted = self.adapted.address;
        for (&self.drawn, [_]u32{ self.width, self.height }) |*d, full| d.* = @max(16, @as(u32, @intFromFloat(@as(f32, @floatFromInt(full)) * self.scale)));
        frame.drawn = self.drawn;

        const panels = s.panels[0..@min(s.panel_count, memory.max_panels)];
        @memcpy(t.panels.items[0..panels.len], panels);
        frame.panels = t.panels.address;
        frame.panel_count = @intCast(panels.len);
        for (panels) |p| frame.panel_top = @max(frame.panel_top, p.center[1] + p.size[1] * 0.5);

        frame.probes = self.probes.address;
        frame.grid = self.grid.count;
        frame.spacing = self.grid.spacing;
        frame.corner = self.grid.corner;
        if (self.map) |*m| m.describe(&frame);
        if (self.land) |*l| {
            l.describe(&frame);
            frame.lamps = t.lamps.address;
            frame.lamp_count = l.nearLamps(camera.position, t.lamps.items[0..max_lamps]);
            frame.size = .{ @intCast(s.grid[0]), @intCast(s.grid[1]), @intCast(s.grid[2]) };
            frame.window = self.grid.around(camera.position, frame.size);
        }

        frame.traced = @intCast(@min(if (strong) boxes.len else level.len, @as(usize, if (self.map != null) 64 else max_traced)));
        frame.level = @intCast(@min(level.len, max_traced));
        const total = self.grid.total();
        frame.first = self.next_probe % total;
        frame.updates = self.probesNow(total);
        // Something was dug or built, so what the probes knew is worth less.
        if (self.land) |*l| if (self.count - l.changed < recent) {
            frame.fresh = 0.2;
        };
        self.next_probe +%= @min(frame.updates, total);
        return frame;
    }

    /// How many light probes to measure in this picture.
    fn probesNow(self: *const Renderer, total: u32) u32 {
        const strong = self.gpu.strong;
        const done = self.next_probe;
        if (self.land) |*l| {
            const soon = self.count - l.changed < recent;
            if (!strong) return if (soon) 128 else 64;
            return if (done < total * 4) 3072 else if (soon) 2048 else 1024;
        }
        // Everything at once for a new level, then a part of the probes each frame.
        if (done < total * 2) return if (strong) 4096 else 1024;
        const full: u32 = if (self.map == null) 2048 else if (strong) 192 else 48;
        // Later on only players move, and they change little.
        return if (done < total * 12 or !strong) full else full / 2;
    }

    /// Chooses where light is measured, and starts over when the level is another one.
    fn placeProbes(self: *Renderer, s: *Shared, level: []const gpu.Box) void {
        const wanted: Grid = if (self.land != null)
            .forBlocks(s.blocks().corner(), self.gpu.strong)
        else if (self.map) |m| m.grid else blk: {
            const number = std.hash.Wyhash.hash(0, std.mem.sliceAsBytes(level));
            break :blk if (number == self.grid.level) self.grid else .over(level, number);
        };
        if (wanted.level == self.grid.level) return;
        _ = dev.DeviceWaitIdle(self.gpu.device);
        self.grid = wanted;
        @memset(std.mem.sliceAsBytes(self.probes.items), 0);
        self.next_probe = 0;
    }

    /// Tells the GPU what to draw, in this order.
    fn record(self: *Renderer, t: *Turn, clock: u32, frame: *const gpu.Frame, boxes: u32) void {
        const cmd = t.cmd;
        const p = &self.pipelines;
        const at = t.frame.address;
        dev.CmdResetQueryPool(cmd, self.clocks, clock, marks);
        self.mark(cmd, clock);
        self.bindings.bind(cmd);
        self.bindings.push(cmd, .{ .frame = at });

        vk.compute(cmd, p.probes, (frame.updates + 15) / 16, 1);
        self.mark(cmd, clock + 1);

        for ([_]vk.Image{ self.shadow, self.color, self.depth, self.hdr, self.far, self.air, self.screen } ++ self.glow) |i| vk.forget(cmd, i);

        self.begin(cmd, self.shadow_size, self.shadow_size, null, self.shadow, null, 1);
        vk.use(cmd, p.box_shadow);
        dev.CmdDraw(cmd, 18, boxes, 0, 0);
        if (self.map) |*m| m.draw(cmd, p.map_shadow, .no_fences);
        if (self.land) |*l| l.draw(cmd, p, frame, .shadow);
        self.people.draw(cmd, &self.bindings, p, at, .shadow);
        dev.CmdEndRendering(cmd);
        vk.ready(cmd, self.shadow);
        self.mark(cmd, clock + 2);

        self.begin(cmd, self.drawn[0], self.drawn[1], self.color, self.depth, self.hdr, 0);
        vk.use(cmd, p.box);
        dev.CmdDraw(cmd, 18, boxes, 0, 0);
        if (self.map) |*m| {
            // Depth first, so the costly part runs only for what can be seen.
            m.draw(cmd, p.map_first, .no_fences);
            m.draw(cmd, p.map, .with_fences);
        }
        if (self.land) |*l| l.draw(cmd, p, frame, .solid);
        self.people.draw(cmd, &self.bindings, p, at, .solid);
        self.people.draw(cmd, &self.bindings, p, at, .line);
        vk.use(cmd, p.sky);
        dev.CmdDraw(cmd, 3, 1, 0, 0);
        self.people.draw(cmd, &self.bindings, p, at, .clear);
        if (self.land) |*l| l.draw(cmd, p, frame, .clear);
        dev.CmdEndRendering(cmd);
        vk.ready(cmd, self.hdr);
        vk.ready(cmd, self.far);
        self.mark(cmd, clock + 3);

        self.bindings.push(cmd, .{ .frame = at });
        if (self.gpu.strong) vk.compute(cmd, p.air, (self.drawn[0] / 2 + 8) / 8, (self.drawn[1] / 2 + 8) / 8);
        for (self.glow, 0..) |i, size| {
            self.bindings.push(cmd, .{ .frame = at, .first_joint = @intCast(size) });
            vk.compute(cmd, p.glow, (i.width + 7) / 8, (i.height + 7) / 8);
        }
        vk.compute(cmd, p.adapt, 1, 1);
        vk.compute(cmd, p.finish, (self.width + 7) / 8, (self.height + 7) / 8);
        vk.ready(cmd, self.screen);
    }

    fn mark(self: *Renderer, cmd: c.VkCommandBuffer, which: u32) void {
        dev.CmdWriteTimestamp2(cmd, c.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT, self.clocks, which);
    }

    /// Everything drawn until `CmdEndRendering` goes into these images. `clear` is the depth of nothing.
    fn begin(self: *Renderer, cmd: c.VkCommandBuffer, width: u32, height: u32, color: ?vk.Image, depth: vk.Image, resolve: ?vk.Image, clear: f32) void {
        var a = c.VkRenderingAttachmentInfo{
            .sType = c.VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO,
            .imageLayout = vk.general,
            .loadOp = c.VK_ATTACHMENT_LOAD_OP_DONT_CARE,
            .storeOp = c.VK_ATTACHMENT_STORE_OP_STORE,
        };
        if (color) |i| a.imageView = i.view;
        if (resolve) |i| {
            a.resolveMode = c.VK_RESOLVE_MODE_AVERAGE_BIT;
            a.resolveImageView = i.view;
            a.resolveImageLayout = vk.general;
            a.storeOp = c.VK_ATTACHMENT_STORE_OP_DONT_CARE;
        }
        var d = c.VkRenderingAttachmentInfo{
            .sType = c.VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO,
            .imageView = depth.view,
            .imageLayout = vk.general,
            .loadOp = c.VK_ATTACHMENT_LOAD_OP_CLEAR,
            .storeOp = if (color == null) c.VK_ATTACHMENT_STORE_OP_STORE else c.VK_ATTACHMENT_STORE_OP_DONT_CARE,
            .clearValue = .{ .depthStencil = .{ .depth = clear } },
        };
        // The finishing passes want to know how far away things are.
        if (color != null) {
            d.resolveMode = c.VK_RESOLVE_MODE_SAMPLE_ZERO_BIT;
            d.resolveImageView = self.far.view;
            d.resolveImageLayout = vk.general;
        }
        const area = c.VkRect2D{ .extent = .{ .width = width, .height = height } };
        dev.CmdBeginRendering(cmd, &.{
            .sType = c.VK_STRUCTURE_TYPE_RENDERING_INFO,
            .renderArea = area,
            .layerCount = 1,
            .colorAttachmentCount = if (color == null) 0 else 1,
            .pColorAttachments = &a,
            .pDepthAttachment = &d,
        });
        dev.CmdSetViewport(cmd, 0, 1, &.{ .width = @floatFromInt(width), .height = @floatFromInt(height), .maxDepth = 1 });
        dev.CmdSetScissor(cmd, 0, 1, &area);
    }

    /// Hands the commands to the GPU. With a window, they wait until its image is free.
    fn send(self: *Renderer, t: *Turn, target: u32) !void {
        const all = c.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT;
        const windowed: u32 = if (self.window != null) 1 else 0;
        const wait = c.VkSemaphoreSubmitInfo{ .sType = c.VK_STRUCTURE_TYPE_SEMAPHORE_SUBMIT_INFO, .semaphore = t.acquired, .stageMask = all };
        const signal = c.VkSemaphoreSubmitInfo{
            .sType = c.VK_STRUCTURE_TYPE_SEMAPHORE_SUBMIT_INFO,
            .semaphore = if (self.window) |*w| w.ready[target] else null,
            .stageMask = all,
        };
        const work = c.VkCommandBufferSubmitInfo{ .sType = c.VK_STRUCTURE_TYPE_COMMAND_BUFFER_SUBMIT_INFO, .commandBuffer = t.cmd };
        try vk.check(dev.QueueSubmit2(self.gpu.queue, 1, &.{
            .sType = c.VK_STRUCTURE_TYPE_SUBMIT_INFO_2,
            .waitSemaphoreInfoCount = windowed,
            .pWaitSemaphoreInfos = &wait,
            .commandBufferInfoCount = 1,
            .pCommandBufferInfos = &work,
            .signalSemaphoreInfoCount = windowed,
            .pSignalSemaphoreInfos = &signal,
        }, t.done));
    }

    // ---- afterwards --------------------------------------------------------------------------------------

    fn readClocks(self: *Renderer, clock: u32) void {
        var at: [marks]u64 = undefined;
        if (dev.GetQueryPoolResults(self.gpu.device, self.clocks, clock, marks, @sizeOf(@TypeOf(at)), &at, 8, c.VK_QUERY_RESULT_64_BIT) != c.VK_SUCCESS) return;
        for (&self.part_ms, 0..) |*ms, i| ms.* = @as(f32, @floatFromInt(at[i + 1] -% at[i])) * self.gpu.clock / 1e6;
        self.gpu_ms = @reduce(.Add, @as(@Vector(parts.len, f32), self.part_ms));
        self.keepUp();
    }

    /// Aims a little below 60 pictures a second. Changes slowly, so it is never seen as a jump.
    fn keepUp(self: *Renderer) void {
        self.smooth_ms = if (self.smooth_ms == 0) self.gpu_ms else self.smooth_ms * 0.9 + self.gpu_ms * 0.1;
        if (self.steady or self.count < 20 or self.count % 10 != 0) return;
        const wish = self.scale * @sqrt(14 / @max(self.smooth_ms, 0.1));
        if (self.smooth_ms > 15.5) self.scale = @max(0.5, @max(wish, self.scale - 0.08));
        if (self.smooth_ms < 12) self.scale = @min(1, @min(wish, self.scale + 0.02));
    }

    /// Reads back the newest frame as rows of red, green, blue, alpha. The caller frees it.
    pub fn picture(self: *Renderer, gpa: std.mem.Allocator) ![]u8 {
        const g = &self.gpu;
        const b = try g.buffer(u8, @as(usize, self.width) * self.height * 4, true);
        defer g.freeBuffer(b);
        const cmd = try g.alone();
        const region = c.VkBufferImageCopy2{
            .sType = c.VK_STRUCTURE_TYPE_BUFFER_IMAGE_COPY_2,
            .imageSubresource = .{ .aspectMask = c.VK_IMAGE_ASPECT_COLOR_BIT, .layerCount = 1 },
            .imageExtent = .{ .width = self.width, .height = self.height, .depth = 1 },
        };
        dev.CmdCopyImageToBuffer2(cmd, &.{
            .sType = c.VK_STRUCTURE_TYPE_COPY_IMAGE_TO_BUFFER_INFO_2,
            .srcImage = self.screen.handle,
            .srcImageLayout = vk.general,
            .dstBuffer = b.handle,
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
        dev.CmdPipelineBarrier2(cmd, &.{ .sType = c.VK_STRUCTURE_TYPE_DEPENDENCY_INFO, .memoryBarrierCount = 1, .pMemoryBarriers = &visible });
        try g.finish();
        return gpa.dupe(u8, b.items);
    }
};
