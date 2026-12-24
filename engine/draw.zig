//! Draws one picture: light, shadows, the world, then the finished colours, to a window or to an image.
const std = @import("std");
const kit = @import("kit");
const vk = @import("vk.zig");
const pack = @import("pack.zig");
const noise = @import("noise.zig");
const view = @import("view.zig");
const body = @import("body.zig");
const Tree = @import("tree.zig").Tree;
const Land = @import("land.zig").Land;
const max_lamps = @import("land.zig").max_lamps;
const pipelines = @import("pipelines.zig");
const Pipelines = pipelines.Pipelines;
const c = vk.c;
const dev = &vk.dev;
const V3 = kit.V3;
const Frame = view.Frame;
const Grid = view.Grid;
const splat = view.splat;

/// Every image stays in this layout, which costs next to nothing on GPUs of today.
const general = c.VK_IMAGE_LAYOUT_GENERAL;
const hdr_format = pipelines.hdr_format;
const depth_format = pipelines.depth_format;
const screen_format = c.VK_FORMAT_R8G8B8A8_UNORM;
/// Frames the CPU may prepare while the GPU is still drawing. More would only add delay.
const ahead = 2;
/// What the GPU is timed on, in the order it is drawn.
pub const parts = [_][]const u8{ "light", "shadows", "world", "finish" };
const marks = parts.len + 1;
/// Boxes that bounced light can see. The level comes first, so this drops players before walls.
const max_traced = 512;

const Turn = struct {
    pool: c.VkCommandPool,
    cmd: c.VkCommandBuffer,
    done: c.VkFence,
    acquired: c.VkSemaphore,
    frame: vk.Buffer,
    boxes: vk.Buffer,
    cast: vk.Buffer,
    /// Panels, then the lamps of a world of blocks.
    extra: vk.Buffer,
    used: bool = false,
};
/// A map on the GPU.
const Map = struct {
    vertices: vk.Buffer,
    indices: vk.Buffer,
    materials: vk.Buffer,
    nodes: vk.Buffer,
    triangles: vk.Buffer,
    lamps: vk.Buffer,
    lamp_count: u32,
    parts: []const pack.Part,
    kinds: []const pack.Material,
    grid: Grid,

    fn buffers(m: Map) [6]vk.Buffer {
        return .{ m.vertices, m.indices, m.materials, m.nodes, m.triangles, m.lamps };
    }
};
/// A character model on the GPU. Its pictures are at `picture` in the big list.
const Doll = struct {
    model: *const body.Model,
    vertices: vk.Buffer,
    indices: vk.Buffer,
    toons: vk.Buffer,
    picture: u32,
    clear: bool,
    outlined: bool,
};
/// Must match `Cast` in shaders/frame.slang.
const Cast = extern struct { vertices: u64, toons: u64, joints: u64, soft: u64, soft_first: u32, soft_count: u32, picture: u32, unused: u32 = 0 };
/// Must match `Push` there.
const Push = extern struct { frame: u64, cast: u64 = 0, joints: u32 = 0, material: u32 = 0 };
const max_pictures = 1024;
/// For the bones and faces of everyone in one picture.
const cast_bytes = 12 * 1024 * 1024;
/// Faces only move this near, in metres. Further away nobody can tell.
const face_reach = 14;
/// Wire fences have holes, so they cast no shadow yet. Must match `fence` in shaders/map.slang.
const fence = 10;

pub const Renderer = struct {
    gpu: vk.Gpu,
    window: ?*c.SDL_Window,
    vsync: bool,
    turns: [ahead]Turn,
    count: u64 = 0,
    /// Smooth edges and sharp shadows cost most, so a GPU inside the CPU gets less of both.
    samples: u32 = 2,
    shadow_size: u32 = 2048,

    set_layout: c.VkDescriptorSetLayout,
    set_pool: c.VkDescriptorPool,
    set: c.VkDescriptorSet,
    layout: c.VkPipelineLayout,
    pipelines: Pipelines = .{},

    probes: vk.Buffer,
    adapted: vk.Buffer,
    grid: Grid = .{},
    map: ?Map = null,
    land: ?Land = null,
    dolls: []Doll = &.{},
    pictures: std.ArrayList(vk.Image) = .empty,
    /// Everyone who was drawn lately, by key.
    bodies: std.AutoHashMapUnmanaged(u64, *body.Body) = .empty,
    /// Who to draw now, and where their numbers are in `Turn.cast`.
    shown: [kit.max_bodies]struct { doll: *const Doll, at: u64 } = undefined,
    shown_count: usize = 0,
    gpa: std.mem.Allocator = undefined,
    drawn_at: f32 = 0,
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

    chain: c.VkSwapchainKHR = null,
    chain_images: [8]c.VkImage = undefined,
    chain_ready: [8]c.VkSemaphore = @splat(null),
    chain_format: c.VkFormat = 0,
    chain_width: u32 = 0,
    chain_height: u32 = 0,
    chain_old: bool = true,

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

    pub fn init(window: ?*c.SDL_Window, wanted: []const u8, width: u32, height: u32, vsync: bool, shaders: []align(4) const u8) !Renderer {
        var r: Renderer = undefined;
        r = .{
            .gpu = try .init(window, wanted),
            .window = window,
            .vsync = vsync,
            .turns = undefined,
            .set_layout = null,
            .set_pool = null,
            .set = null,
            .layout = null,
            .shadow = undefined,
            .probes = undefined,
            .adapted = undefined,
            .clocks = null,
        };
        if (r.gpu.strong) {
            r.samples = 4;
            r.shadow_size = 4096;
        }
        const d = r.gpu.device;
        for (&r.turns) |*t| {
            t.* = .{
                .pool = null,
                .cmd = null,
                .done = null,
                .acquired = null,
                .frame = try r.gpu.buffer(@sizeOf(Frame), false),
                .boxes = try r.gpu.buffer(@sizeOf(kit.DrawBox) * kit.max_boxes, false),
                .cast = try r.gpu.buffer(cast_bytes, false),
                .extra = try r.gpu.buffer(@sizeOf(kit.Panel) * kit.max_panels + 16 * max_lamps, false),
            };
            try vk.check(dev.CreateCommandPool(d, &.{
                .sType = c.VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO,
                .queueFamilyIndex = r.gpu.family,
            }, null, &t.pool));
            try vk.check(dev.AllocateCommandBuffers(d, &.{
                .sType = c.VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO,
                .commandPool = t.pool,
                .level = c.VK_COMMAND_BUFFER_LEVEL_PRIMARY,
                .commandBufferCount = 1,
            }, &t.cmd));
            try vk.check(dev.CreateFence(d, &.{ .sType = c.VK_STRUCTURE_TYPE_FENCE_CREATE_INFO, .flags = c.VK_FENCE_CREATE_SIGNALED_BIT }, null, &t.done));
            t.acquired = try r.semaphore();
        }
        try vk.check(dev.CreateQueryPool(d, &.{
            .sType = c.VK_STRUCTURE_TYPE_QUERY_POOL_CREATE_INFO,
            .queryType = c.VK_QUERY_TYPE_TIMESTAMP,
            .queryCount = ahead * marks,
        }, null, &r.clocks));
        r.probes = try r.gpu.buffer(view.probe_bytes, false);
        r.adapted = try r.gpu.buffer(8, false);
        @memset(r.adapted.bytes, 0);
        r.shadow = try r.gpu.image(r.shadow_size, r.shadow_size, depth_format, c.VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT | c.VK_IMAGE_USAGE_SAMPLED_BIT, 1);
        try r.makeSet();
        try r.addNoise();
        try r.setShaders(shaders);
        try r.resize(width, height);
        return r;
    }

    pub fn deinit(r: *Renderer) void {
        const d = r.gpu.device;
        _ = dev.DeviceWaitIdle(d);
        r.freeChain();
        r.freeTargets();
        r.gpu.freeImage(r.shadow);
        if (r.land) |*l| l.deinit(&r.gpu);
        if (r.map) |m| for (m.buffers()) |b| r.gpu.freeBuffer(b);
        for (r.dolls) |x| for ([_]vk.Buffer{ x.vertices, x.indices, x.toons }) |b| r.gpu.freeBuffer(b);
        for (r.pictures.items) |i| r.gpu.freeImage(i);
        var each = r.bodies.valueIterator();
        while (each.next()) |b| {
            b.*.free(r.gpa);
            r.gpa.destroy(b.*);
        }
        r.pictures.deinit(std.heap.page_allocator);
        if (r.dolls.len > 0) {
            r.bodies.deinit(r.gpa);
            r.gpa.free(r.dolls);
        }
        r.gpu.freeBuffer(r.probes);
        r.gpu.freeBuffer(r.adapted);
        r.pipelines.free(d);
        dev.DestroyPipelineLayout(d, r.layout, null);
        dev.DestroyDescriptorPool(d, r.set_pool, null);
        dev.DestroyDescriptorSetLayout(d, r.set_layout, null);
        dev.DestroyQueryPool(d, r.clocks, null);
        for (r.turns) |t| {
            dev.DestroyCommandPool(d, t.pool, null);
            dev.DestroyFence(d, t.done, null);
            dev.DestroySemaphore(d, t.acquired, null);
            r.gpu.freeBuffer(t.frame);
            r.gpu.freeBuffer(t.boxes);
            r.gpu.freeBuffer(t.cast);
            r.gpu.freeBuffer(t.extra);
        }
        r.gpu.deinit();
    }

    /// The map stays in use, so `p` must live as long as the renderer. Call it once, before the first frame.
    pub fn setMap(r: *Renderer, gpa: std.mem.Allocator, p: pack.Pack) !void {
        const tree: Tree = try .build(gpa, p);
        defer tree.free(gpa);
        const top = tree.nodes[0];
        const lamps = p.list(pack.Lamp, "lamps");
        r.map = .{
            .vertices = try r.upload(p.list(pack.Vertex, "vertices")),
            .indices = try r.upload(p.list(u32, "indices")),
            .materials = try r.upload(p.list(pack.Material, "material")),
            .nodes = try r.upload(tree.nodes),
            .triangles = try r.upload(tree.triangles),
            .lamps = try r.upload(lamps),
            .lamp_count = @intCast(lamps.len),
            .parts = p.list(pack.Part, "parts"),
            .kinds = p.list(pack.Material, "material"),
            .grid = .between(top.low, top.high, 1),
        };
    }
    /// Characters to draw. They must live as long as the renderer. Call it once, before the first frame.
    pub fn setModels(r: *Renderer, gpa: std.mem.Allocator, models: []const body.Model) !void {
        r.gpa = gpa;
        if (models.len == 0) return;
        r.dolls = try gpa.alloc(Doll, models.len);
        for (models, r.dolls) |*m, *d| {
            d.* = .{
                .model = m,
                .vertices = try r.upload(m.file.list(pack.Vertex, "vertices")),
                .indices = try r.upload(m.file.list(u32, "indices")),
                .toons = try r.upload(m.toons),
                .picture = @intCast(r.pictures.items.len),
                .clear = false,
                .outlined = false,
            };
            for (m.toons) |t| {
                d.clear = d.clear or t.clear();
                d.outlined = d.outlined or t.outlined();
            }
            const pixels = try r.upload(m.file.list(u8, "pixels"));
            defer r.gpu.freeBuffer(pixels);
            for (m.file.list(body.Texture, "textures")) |t| {
                const format: c.VkFormat = if (t.color != 0) c.VK_FORMAT_BC7_SRGB_BLOCK else c.VK_FORMAT_BC7_UNORM_BLOCK;
                try r.addPicture(t, format, 4, 16, pixels);
            }
        }
    }
    /// Must come first, because the shaders look for it at picture 0.
    fn addNoise(r: *Renderer) !void {
        const pixels = try r.gpu.buffer(noise.bytes, false);
        defer r.gpu.freeBuffer(pixels);
        const made = try noise.make(std.heap.page_allocator, pixels.bytes);
        try r.addPicture(.{
            .width = noise.size,
            .height = noise.size,
            .levels = made.levels,
            .first = 0,
            .size = made.bytes,
            .color = 0,
            .unused = @splat(0),
        }, c.VK_FORMAT_R8_UNORM, 1, 1, pixels);
    }
    /// `side` and `unit`: how many pixels each way are stored together, and in how many bytes.
    fn addPicture(r: *Renderer, t: body.Texture, format: c.VkFormat, side: u32, unit: u32, pixels: vk.Buffer) !void {
        if (r.pictures.items.len == max_pictures) return error.TooManyPictures;
        const image = try r.gpu.imageWith(t.width, t.height, format, c.VK_IMAGE_USAGE_SAMPLED_BIT | c.VK_IMAGE_USAGE_TRANSFER_DST_BIT, 1, t.levels);
        errdefer r.gpu.freeImage(image);
        var regions: [14]c.VkBufferImageCopy2 = undefined;
        var at: u64 = t.first;
        for (regions[0..t.levels], 0..) |*x, i| {
            const w = @max(1, t.width >> @intCast(i));
            const h = @max(1, t.height >> @intCast(i));
            x.* = .{
                .sType = c.VK_STRUCTURE_TYPE_BUFFER_IMAGE_COPY_2,
                .bufferOffset = at,
                .imageSubresource = .{ .aspectMask = c.VK_IMAGE_ASPECT_COLOR_BIT, .mipLevel = @intCast(i), .layerCount = 1 },
                .imageExtent = .{ .width = w, .height = h, .depth = 1 },
            };
            at += @as(u64, (w + side - 1) / side) * ((h + side - 1) / side) * unit;
        }
        if (at != @as(u64, t.first) + t.size) return error.BrokenFile;
        const turn = &r.turns[0];
        _ = dev.DeviceWaitIdle(r.gpu.device);
        try vk.check(dev.ResetCommandPool(r.gpu.device, turn.pool, 0));
        try vk.check(dev.BeginCommandBuffer(turn.cmd, &.{ .sType = c.VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO }));
        vk.barrier(turn.cmd, image.handle, format, c.VK_IMAGE_LAYOUT_UNDEFINED, general);
        dev.CmdCopyBufferToImage2(turn.cmd, &.{
            .sType = c.VK_STRUCTURE_TYPE_COPY_BUFFER_TO_IMAGE_INFO_2,
            .srcBuffer = pixels.handle,
            .dstImage = image.handle,
            .dstImageLayout = general,
            .regionCount = t.levels,
            .pRegions = &regions,
        });
        vk.barrier(turn.cmd, image.handle, format, general, general);
        try vk.check(dev.EndCommandBuffer(turn.cmd));
        const work = c.VkCommandBufferSubmitInfo{ .sType = c.VK_STRUCTURE_TYPE_COMMAND_BUFFER_SUBMIT_INFO, .commandBuffer = turn.cmd };
        try vk.check(dev.QueueSubmit2(r.gpu.queue, 1, &.{
            .sType = c.VK_STRUCTURE_TYPE_SUBMIT_INFO_2,
            .commandBufferInfoCount = 1,
            .pCommandBufferInfos = &work,
        }, null));
        _ = dev.DeviceWaitIdle(r.gpu.device);
        try r.pictures.append(std.heap.page_allocator, image);
        const info = c.VkDescriptorImageInfo{ .imageView = image.view, .imageLayout = general };
        dev.UpdateDescriptorSets(r.gpu.device, 1, &.{
            .sType = c.VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET,
            .dstSet = r.set,
            .dstBinding = 4,
            .dstArrayElement = @intCast(r.pictures.items.len - 1),
            .descriptorCount = 1,
            .descriptorType = c.VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE,
            .pImageInfo = &info,
        }, 0, null);
    }

    /// Moves everyone and writes their bones for the GPU.
    fn animate(r: *Renderer, t: *Turn, looks: []const kit.DrawBody, eye: V3, dt: f32) !void {
        r.shown_count = 0;
        if (r.dolls.len == 0) return;
        var used: usize = 0;
        for (looks) |x| {
            if (x.model >= r.dolls.len) continue;
            const doll = &r.dolls[x.model];
            const m = doll.model;
            const found = try r.bodies.getOrPut(r.gpa, @as(u64, x.model) << 32 | x.key);
            if (!found.found_existing) {
                errdefer _ = r.bodies.remove(@as(u64, x.model) << 32 | x.key);
                const new = try r.gpa.create(body.Body);
                errdefer r.gpa.destroy(new);
                new.* = try .init(r.gpa, m);
                found.value_ptr.* = new;
            }
            const b = found.value_ptr.*;
            b.last_used = r.count;
            b.step(x, eye, dt);
            const soft: usize = if (kit.length(@as(V3, x.feet) - eye) < face_reach) m.soft_count else 0;
            // Up close every character has materials of its own, because expressions may change them.
            const toons: usize = if (soft > 0 and m.changes.len > 0) m.toons.len else 0;
            const toons_at = used + @sizeOf(Cast);
            const joints_at = std.mem.alignForward(usize, toons_at + toons * @sizeOf(body.Toon), 16);
            const soft_at = joints_at + m.joints.len * 48;
            const end = std.mem.alignForward(usize, soft_at + soft * 32, 16);
            if (end > cast_bytes) break;
            const bytes = t.cast.bytes;
            b.write(@as([*][12]f32, @ptrCast(@alignCast(bytes[joints_at..].ptr)))[0..m.joints.len]);
            if (toons > 0) b.writeToons(@as([*]body.Toon, @ptrCast(@alignCast(bytes[toons_at..].ptr)))[0..toons]);
            if (soft > 0) b.writeFace(@as([*][8]f32, @ptrCast(@alignCast(bytes[soft_at..].ptr)))[0..soft]);
            const cast: Cast = .{
                .vertices = doll.vertices.address,
                .toons = if (toons > 0) t.cast.address + toons_at else doll.toons.address,
                .joints = t.cast.address + joints_at,
                .soft = t.cast.address + soft_at,
                .soft_first = m.soft_first,
                .soft_count = @intCast(soft),
                .picture = doll.picture,
            };
            @memcpy(bytes[used..][0..@sizeOf(Cast)], std.mem.asBytes(&cast));
            r.shown[r.shown_count] = .{ .doll = doll, .at = t.cast.address + used };
            r.shown_count += 1;
            used = end;
        }
        // Forget those nobody has drawn for some seconds.
        if (r.count % 256 == 0) {
            var gone: [64]u64 = undefined;
            var n: usize = 0;
            var each = r.bodies.iterator();
            while (each.next()) |e| if (e.value_ptr.*.last_used + 600 < r.count and n < gone.len) {
                gone[n] = e.key_ptr.*;
                n += 1;
            };
            for (gone[0..n]) |k| {
                const b = r.bodies.fetchRemove(k).?.value;
                b.free(r.gpa);
                r.gpa.destroy(b);
            }
        }
    }
    /// What of the world is drawn: into the shadow map, or what is solid, outlined or see-through.
    const Which = enum { shadow, solid, line, clear };
    fn drawBodies(r: *Renderer, cmd: c.VkCommandBuffer, frame: u64, which: Which) void {
        if (r.shown_count == 0) return;
        const p = r.pipelines;
        dev.CmdBindPipeline(cmd, c.VK_PIPELINE_BIND_POINT_GRAPHICS, switch (which) {
            .shadow => p.doll_shadow,
            .solid => p.doll,
            .line => p.doll_line,
            .clear => p.doll_clear,
        });
        for (r.shown[0..r.shown_count]) |s| {
            const d = s.doll;
            if ((which == .clear and !d.clear) or (which == .line and !d.outlined)) continue;
            dev.CmdBindIndexBuffer(cmd, d.indices.handle, 0, c.VK_INDEX_TYPE_UINT32);
            for (d.model.parts) |x| {
                const toon = d.model.toons[x.material];
                // Parts made only for looking out of the character's own eyes.
                if (x.view == 2) continue;
                switch (which) {
                    .shadow, .solid => if (toon.clear()) continue,
                    .line => if (!toon.outlined()) continue,
                    .clear => if (!toon.clear()) continue,
                }
                const both = toon.mode & 4 != 0 or which == .shadow;
                dev.CmdSetCullMode(cmd, if (which == .line) c.VK_CULL_MODE_FRONT_BIT else if (both) c.VK_CULL_MODE_NONE else c.VK_CULL_MODE_BACK_BIT);
                r.push(cmd, .{ .frame = frame, .cast = s.at, .joints = x.joints, .material = x.material });
                dev.CmdDrawIndexed(cmd, x.count, 1, x.first, 0, 0);
            }
        }
    }
    fn upload(r: *Renderer, items: anytype) !vk.Buffer {
        const bytes = std.mem.sliceAsBytes(items);
        const b = try r.gpu.buffer(@max(16, bytes.len), false);
        @memcpy(b.bytes[0..bytes.len], bytes);
        return b;
    }

    fn semaphore(r: *Renderer) !c.VkSemaphore {
        var s: c.VkSemaphore = null;
        try vk.check(dev.CreateSemaphore(r.gpu.device, &.{ .sType = c.VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO }, null, &s));
        return s;
    }

    // ---- what shaders can reach ------------------------------------------------------------------------

    fn makeSet(r: *Renderer) !void {
        const d = r.gpu.device;
        var smooth: c.VkSampler = null;
        var compare: c.VkSampler = null;
        var sampler = c.VkSamplerCreateInfo{
            .sType = c.VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO,
            .magFilter = c.VK_FILTER_LINEAR,
            .minFilter = c.VK_FILTER_LINEAR,
            .addressModeU = c.VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE,
            .addressModeV = c.VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE,
            .addressModeW = c.VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE,
        };
        try vk.check(dev.CreateSampler(d, &sampler, null, &smooth));
        sampler.compareEnable = 1;
        sampler.compareOp = c.VK_COMPARE_OP_LESS_OR_EQUAL;
        try vk.check(dev.CreateSampler(d, &sampler, null, &compare));

        var tiled: c.VkSampler = null;
        sampler.compareEnable = 0;
        sampler.addressModeU = c.VK_SAMPLER_ADDRESS_MODE_REPEAT;
        sampler.addressModeV = c.VK_SAMPLER_ADDRESS_MODE_REPEAT;
        sampler.mipmapMode = c.VK_SAMPLER_MIPMAP_MODE_LINEAR;
        sampler.maxLod = c.VK_LOD_CLAMP_NONE;
        sampler.anisotropyEnable = 1;
        sampler.maxAnisotropy = if (r.gpu.strong) 8 else 2;
        try vk.check(dev.CreateSampler(d, &sampler, null, &tiled));

        const all = c.VK_SHADER_STAGE_ALL;
        const bindings = [_]c.VkDescriptorSetLayoutBinding{
            .{ .binding = 0, .descriptorType = c.VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE, .descriptorCount = 8, .stageFlags = all },
            .{ .binding = 1, .descriptorType = c.VK_DESCRIPTOR_TYPE_STORAGE_IMAGE, .descriptorCount = 8, .stageFlags = all },
            .{ .binding = 2, .descriptorType = c.VK_DESCRIPTOR_TYPE_SAMPLER, .descriptorCount = 1, .stageFlags = all, .pImmutableSamplers = &smooth },
            .{
                .binding = 3,
                .descriptorType = c.VK_DESCRIPTOR_TYPE_SAMPLER,
                .descriptorCount = 1,
                .stageFlags = all,
                .pImmutableSamplers = &compare,
            },
            .{ .binding = 4, .descriptorType = c.VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE, .descriptorCount = max_pictures, .stageFlags = all },
            .{ .binding = 5, .descriptorType = c.VK_DESCRIPTOR_TYPE_SAMPLER, .descriptorCount = 1, .stageFlags = all, .pImmutableSamplers = &tiled },
        };
        // Only as many pictures as there are will be filled in.
        const holes = [bindings.len]c.VkDescriptorBindingFlags{ 0, 0, 0, 0, c.VK_DESCRIPTOR_BINDING_PARTIALLY_BOUND_BIT, 0 };
        const flags = c.VkDescriptorSetLayoutBindingFlagsCreateInfo{
            .sType = c.VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_BINDING_FLAGS_CREATE_INFO,
            .bindingCount = holes.len,
            .pBindingFlags = &holes,
        };
        try vk.check(dev.CreateDescriptorSetLayout(d, &.{
            .sType = c.VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO,
            .pNext = &flags,
            .bindingCount = bindings.len,
            .pBindings = &bindings,
        }, null, &r.set_layout));
        const sizes = [_]c.VkDescriptorPoolSize{
            .{ .type = c.VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE, .descriptorCount = 8 + max_pictures },
            .{ .type = c.VK_DESCRIPTOR_TYPE_STORAGE_IMAGE, .descriptorCount = 8 },
            .{ .type = c.VK_DESCRIPTOR_TYPE_SAMPLER, .descriptorCount = 3 },
        };
        try vk.check(dev.CreateDescriptorPool(d, &.{
            .sType = c.VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO,
            .maxSets = 1,
            .poolSizeCount = sizes.len,
            .pPoolSizes = &sizes,
        }, null, &r.set_pool));
        try vk.check(dev.AllocateDescriptorSets(d, &.{
            .sType = c.VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO,
            .descriptorPool = r.set_pool,
            .descriptorSetCount = 1,
            .pSetLayouts = &r.set_layout,
        }, &r.set));
        const range = c.VkPushConstantRange{ .stageFlags = all, .size = @sizeOf(Push) };
        try vk.check(dev.CreatePipelineLayout(d, &.{
            .sType = c.VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO,
            .setLayoutCount = 1,
            .pSetLayouts = &r.set_layout,
            .pushConstantRangeCount = 1,
            .pPushConstantRanges = &range,
        }, null, &r.layout));
    }
    fn writeSet(r: *Renderer) void {
        // Every place is filled, because a shader may only declare places that hold something.
        var info: [16]c.VkDescriptorImageInfo = undefined;
        var writes: [16]c.VkWriteDescriptorSet = undefined;
        for (0..8) |i| {
            // Numbered as in shaders/frame.slang.
            const read = [8]vk.Image{ r.hdr, r.shadow, r.far, r.air, r.glow[0], r.glow[1], r.glow[2], r.hdr };
            const written = [8]vk.Image{ r.screen, r.air, r.glow[0], r.glow[1], r.glow[2], r.screen, r.screen, r.screen };
            info[i] = .{ .imageView = read[i].view, .imageLayout = general };
            info[8 + i] = .{ .imageView = written[i].view, .imageLayout = general };
        }
        for (0..16) |i| writes[i] = .{
            .sType = c.VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET,
            .dstSet = r.set,
            .dstBinding = if (i < 8) 0 else 1,
            .dstArrayElement = @intCast(i % 8),
            .descriptorCount = 1,
            .descriptorType = if (i < 8) c.VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE else c.VK_DESCRIPTOR_TYPE_STORAGE_IMAGE,
            .pImageInfo = &info[i],
        };
        dev.UpdateDescriptorSets(r.gpu.device, writes.len, &writes, 0, null);
    }

    /// Used at the start and whenever a shader file changes. On failure the old shaders stay in use.
    pub fn setShaders(r: *Renderer, code: []align(4) const u8) !void {
        const new: Pipelines = try .init(r.gpu.device, r.layout, r.samples, code);
        _ = dev.DeviceWaitIdle(r.gpu.device);
        r.pipelines.free(r.gpu.device);
        r.pipelines = new;
    }

    // ---- images and the window ---------------------------------------------------------------------------

    pub fn resize(r: *Renderer, width: u32, height: u32) !void {
        if (width == r.width and height == r.height) return;
        _ = dev.DeviceWaitIdle(r.gpu.device);
        if (r.width != 0) r.freeTargets();
        r.width = width;
        r.height = height;
        const attach = c.VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT;
        r.color = try r.gpu.image(width, height, hdr_format, attach, r.samples);
        r.depth = try r.gpu.image(width, height, depth_format, c.VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT, r.samples);
        r.hdr = try r.gpu.image(width, height, hdr_format, attach | c.VK_IMAGE_USAGE_SAMPLED_BIT, 1);
        r.far = try r.gpu.image(width, height, depth_format, c.VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT | c.VK_IMAGE_USAGE_SAMPLED_BIT, 1);
        const both = c.VK_IMAGE_USAGE_STORAGE_BIT | c.VK_IMAGE_USAGE_SAMPLED_BIT;
        const fine = c.VK_FORMAT_R16G16B16A16_SFLOAT;
        r.air = try r.gpu.image((width + 1) / 2, (height + 1) / 2, fine, both, 1);
        for (&r.glow, [_]u32{ 4, 16, 64 }) |*i, by| i.* = try r.gpu.image((width + by - 1) / by, (height + by - 1) / by, fine, both, 1);
        r.screen = try r.gpu.image(width, height, screen_format, c.VK_IMAGE_USAGE_STORAGE_BIT | c.VK_IMAGE_USAGE_TRANSFER_SRC_BIT, 1);
        r.writeSet();
    }
    fn freeTargets(r: *Renderer) void {
        for ([_]vk.Image{ r.color, r.depth, r.hdr, r.far, r.air, r.screen } ++ r.glow) |i| r.gpu.freeImage(i);
    }
    fn freeChain(r: *Renderer) void {
        for (&r.chain_ready) |*s| {
            if (s.* != null) dev.DestroySemaphore(r.gpu.device, s.*, null);
            s.* = null;
        }
        if (r.chain != null) vk.win.DestroySwapchainKHR(r.gpu.device, r.chain, null);
        r.chain = null;
    }
    fn makeChain(r: *Renderer) !void {
        const g = &r.gpu;
        _ = dev.DeviceWaitIdle(g.device);
        r.freeChain();
        var caps: c.VkSurfaceCapabilitiesKHR = undefined;
        try vk.check(vk.in.GetPhysicalDeviceSurfaceCapabilitiesKHR(g.physical, g.surface, &caps));
        var w: c_int = 0;
        var h: c_int = 0;
        _ = c.SDL_GetWindowSizeInPixels(r.window, &w, &h);
        const free = caps.currentExtent.width == std.math.maxInt(u32);
        r.chain_width = if (free) std.math.clamp(@as(u32, @intCast(w)), caps.minImageExtent.width, caps.maxImageExtent.width) else caps.currentExtent.width;
        r.chain_height = if (free) std.math.clamp(@as(u32, @intCast(h)), caps.minImageExtent.height, caps.maxImageExtent.height) else caps.currentExtent.height;
        if (r.chain_width == 0 or r.chain_height == 0) return;

        var formats: [64]c.VkSurfaceFormatKHR = undefined;
        var n: u32 = formats.len;
        _ = vk.in.GetPhysicalDeviceSurfaceFormatsKHR(g.physical, g.surface, &n, &formats);
        var format = formats[0];
        for (formats[0..n]) |f| if (f.format == c.VK_FORMAT_B8G8R8A8_UNORM or f.format == c.VK_FORMAT_R8G8B8A8_UNORM) {
            format = f;
            break;
        };
        var modes: [16]c.VkPresentModeKHR = undefined;
        n = modes.len;
        _ = vk.in.GetPhysicalDeviceSurfacePresentModesKHR(g.physical, g.surface, &n, &modes);
        var mode: c.VkPresentModeKHR = c.VK_PRESENT_MODE_FIFO_KHR;
        if (!r.vsync) for (modes[0..n]) |m| if (m == c.VK_PRESENT_MODE_MAILBOX_KHR) {
            mode = m;
        };
        r.chain_format = format.format;
        const most = if (caps.maxImageCount == 0) 8 else @min(8, caps.maxImageCount);
        try vk.check(vk.win.CreateSwapchainKHR(g.device, &.{
            .sType = c.VK_STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR,
            .surface = g.surface,
            .minImageCount = @min(most, @max(3, caps.minImageCount)),
            .imageFormat = format.format,
            .imageColorSpace = format.colorSpace,
            .imageExtent = .{ .width = r.chain_width, .height = r.chain_height },
            .imageArrayLayers = 1,
            .imageUsage = c.VK_IMAGE_USAGE_TRANSFER_DST_BIT,
            .preTransform = caps.currentTransform,
            .compositeAlpha = c.VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR,
            .presentMode = mode,
            .clipped = 1,
        }, null, &r.chain));
        n = r.chain_images.len;
        try vk.check(vk.win.GetSwapchainImagesKHR(g.device, r.chain, &n, &r.chain_images));
        for (r.chain_ready[0..n]) |*s| s.* = try r.semaphore();
        r.chain_old = false;
        try r.resize(r.chain_width, r.chain_height);
    }
    /// The window changed size, or something else made the images on it outdated.
    pub fn windowChanged(r: *Renderer) void {
        r.chain_old = true;
    }

    // ---- one frame ---------------------------------------------------------------------------------------

    /// Draws what the game put into `s`.
    pub fn draw(r: *Renderer, camera: kit.Camera, s: *kit.Shared, time: f32) !void {
        const g = &r.gpu;
        if (r.window != null and r.chain_old) try r.makeChain();
        if (r.window != null and r.chain == null) return;
        const t = &r.turns[r.count % ahead];
        const clock: u32 = @intCast(r.count % ahead * marks);
        try vk.check(dev.WaitForFences(g.device, 1, &t.done, 1, std.math.maxInt(u64)));

        // Which of the window's images to show it on.
        var target: u32 = 0;
        if (r.window != null) vk.check(vk.win.AcquireNextImageKHR(g.device, r.chain, std.math.maxInt(u64), t.acquired, null, &target)) catch |e| {
            if (e != error.OutOfDate) return e;
            r.chain_old = true;
            return;
        };
        if (t.used) r.readClocks(clock);
        try vk.check(dev.ResetFences(g.device, 1, &t.done));
        r.count += 1;
        t.used = true;

        const boxes = s.boxes[0..@min(s.box_count, kit.max_boxes)];
        @memcpy(t.boxes.bytes[0 .. boxes.len * @sizeOf(kit.DrawBox)], std.mem.sliceAsBytes(boxes));
        const frame = try r.prepare(t, camera, s, boxes, time);
        @memcpy(t.frame.bytes, std.mem.asBytes(&frame));
        try r.animate(t, s.bodies[0..@min(s.body_count, kit.max_bodies)], camera.position, time - r.drawn_at);
        r.drawn_at = time;

        try vk.check(dev.ResetCommandPool(g.device, t.pool, 0));
        try vk.check(dev.BeginCommandBuffer(t.cmd, &.{
            .sType = c.VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO,
            .flags = c.VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT,
        }));
        r.record(t, clock, &frame, s, @intCast(boxes.len));
        if (r.window != null) r.copyToWindow(t.cmd, r.chain_images[target]);
        r.mark(t.cmd, clock + 4);
        try vk.check(dev.EndCommandBuffer(t.cmd));
        try r.send(t, target);
    }

    fn readClocks(r: *Renderer, clock: u32) void {
        var at: [marks]u64 = undefined;
        if (dev.GetQueryPoolResults(r.gpu.device, r.clocks, clock, marks, @sizeOf(@TypeOf(at)), &at, 8, c.VK_QUERY_RESULT_64_BIT) != c.VK_SUCCESS) return;
        for (&r.part_ms, 0..) |*ms, i| ms.* = @as(f32, @floatFromInt(at[i + 1] -% at[i])) * r.gpu.clock / 1e6;
        r.gpu_ms = @reduce(.Add, @as(@Vector(parts.len, f32), r.part_ms));
        r.keepUp();
    }

    /// Everything the shaders need to know about this picture.
    fn prepare(r: *Renderer, t: *Turn, camera: kit.Camera, s: *kit.Shared, boxes: []const kit.DrawBox, time: f32) !Frame {
        const strong = r.gpu.strong;
        const level = boxes[0..@min(s.level_count, boxes.len)];
        if (r.land == null and s.grid[0] > 0) r.land = try .init(r.gpa, &r.gpu, s);
        if (r.land) |*l| try l.update(s, r.count);
        r.placeProbes(s, level);

        var frame = view.look(camera, @as(f32, @floatFromInt(r.width)) / @as(f32, @floatFromInt(r.height)), s.sky, r.shadow_size, time);
        frame.strong = @intFromBool(strong);
        frame.tick = @truncate(r.count);
        frame.boxes = t.boxes.address;
        frame.adapted = r.adapted.address;
        for (&r.drawn, [_]u32{ r.width, r.height }) |*d, full| d.* = @max(16, @as(u32, @intFromFloat(@as(f32, @floatFromInt(full)) * r.scale)));
        frame.drawn = r.drawn;

        const panels = s.panels[0..@min(s.panel_count, kit.max_panels)];
        @memcpy(t.extra.bytes[0..std.mem.sliceAsBytes(panels).len], std.mem.sliceAsBytes(panels));
        frame.panels = t.extra.address;
        frame.panel_count = @intCast(panels.len);
        for (panels) |p| frame.panel_top = @max(frame.panel_top, p.center[1] + p.size[1] * 0.5);

        frame.probes = r.probes.address;
        frame.grid = r.grid.count;
        frame.spacing = r.grid.spacing;
        frame.corner = r.grid.corner;
        if (r.map) |m| {
            frame.vertices = m.vertices.address;
            frame.materials = m.materials.address;
            frame.nodes = m.nodes.address;
            frame.triangles = m.triangles.address;
            frame.lamps = m.lamps.address;
            frame.lamp_count = m.lamp_count;
        }
        if (r.land) |*l| {
            const lamps_at = @sizeOf(kit.Panel) * kit.max_panels;
            frame.lamps = t.extra.address + lamps_at;
            frame.lamp_count = l.nearLamps(camera.position, @ptrCast(@alignCast(t.extra.bytes[lamps_at..].ptr)));
            frame.cells = l.cells.address;
            frame.kinds = l.kinds.address;
            frame.faces = l.faces.address;
            frame.size = .{ @intCast(s.grid[0]), @intCast(s.grid[1]), @intCast(s.grid[2]) };
            frame.window = r.grid.around(camera.position, frame.size);
        }

        frame.traced = @intCast(@min(if (strong) boxes.len else level.len, @as(usize, if (r.map != null) 64 else max_traced)));
        frame.level = @intCast(@min(level.len, max_traced));
        const total = r.grid.total();
        frame.first = r.next_probe % total;
        if (r.land) |*l| {
            const soon = r.count - l.changed < 90;
            if (soon) frame.fresh = 0.2;
            frame.updates = if (!strong)
                @as(u32, if (soon) 128 else 64)
            else if (r.next_probe < total * 4) 3072 else if (soon) 2048 else 1024;
        } else {
            // Everything at once for a new level, then a part of the probes each frame.
            const full = @as(u32, if (r.map == null) 2048 else if (strong) 192 else 48);
            // Later on only players move, and they change little.
            frame.updates = if (r.next_probe < total * 2)
                @as(u32, if (strong) 4096 else 1024)
            else if (r.next_probe < total * 12 or !strong) full else full / 2;
        }
        r.next_probe +%= @min(frame.updates, total);
        return frame;
    }

    /// Chooses where light is measured, and starts over when the level is another one.
    fn placeProbes(r: *Renderer, s: *kit.Shared, level: []const kit.DrawBox) void {
        const wanted: Grid = if (r.land != null)
            .forBlocks(kit.Cells.of(s).corner(), r.gpu.strong)
        else if (r.map) |m| m.grid else blk: {
            const number = std.hash.Wyhash.hash(0, std.mem.sliceAsBytes(level));
            break :blk if (number == r.grid.level) r.grid else .over(level, number);
        };
        if (wanted.level == r.grid.level) return;
        _ = dev.DeviceWaitIdle(r.gpu.device);
        r.grid = wanted;
        @memset(r.probes.bytes, 0);
        r.next_probe = 0;
    }

    /// Tells the GPU what to draw, in this order.
    fn record(r: *Renderer, t: *Turn, clock: u32, frame: *const Frame, s: *const kit.Shared, boxes: u32) void {
        const cmd = t.cmd;
        const p = r.pipelines;
        dev.CmdResetQueryPool(cmd, r.clocks, clock, marks);
        r.mark(cmd, clock);
        for ([_]u32{
            c.VK_PIPELINE_BIND_POINT_GRAPHICS,
            c.VK_PIPELINE_BIND_POINT_COMPUTE,
        }) |point| dev.CmdBindDescriptorSets(cmd, point, r.layout, 0, 1, &r.set, 0, null);
        r.push(cmd, .{ .frame = t.frame.address });

        r.compute(cmd, p.probes, (frame.updates + 15) / 16, 1);
        r.mark(cmd, clock + 1);

        for ([_]vk.Image{
            r.shadow,
            r.color,
            r.depth,
            r.hdr,
            r.far,
            r.air,
            r.screen,
        } ++ r.glow) |i| vk.barrier(cmd, i.handle, i.format, c.VK_IMAGE_LAYOUT_UNDEFINED, general);

        r.begin(cmd, r.shadow_size, r.shadow_size, null, r.shadow, null, 1);
        dev.CmdBindPipeline(cmd, c.VK_PIPELINE_BIND_POINT_GRAPHICS, p.box_shadow);
        dev.CmdDraw(cmd, 18, boxes, 0, 0);
        r.drawMap(cmd, p.map_shadow, true);
        r.drawLand(cmd, frame, s, .shadow);
        r.drawBodies(cmd, t.frame.address, .shadow);
        dev.CmdEndRendering(cmd);
        vk.barrier(cmd, r.shadow.handle, r.shadow.format, general, general);
        r.mark(cmd, clock + 2);

        r.begin(cmd, r.drawn[0], r.drawn[1], r.color, r.depth, r.hdr, 0);
        dev.CmdBindPipeline(cmd, c.VK_PIPELINE_BIND_POINT_GRAPHICS, p.box);
        dev.CmdDraw(cmd, 18, boxes, 0, 0);
        // Depth first, so the costly part runs only for what can be seen.
        r.drawMap(cmd, p.map_first, true);
        r.drawMap(cmd, p.map, false);
        r.drawLand(cmd, frame, s, .solid);
        r.drawBodies(cmd, t.frame.address, .solid);
        r.drawBodies(cmd, t.frame.address, .line);
        dev.CmdBindPipeline(cmd, c.VK_PIPELINE_BIND_POINT_GRAPHICS, p.sky);
        dev.CmdDraw(cmd, 3, 1, 0, 0);
        r.drawBodies(cmd, t.frame.address, .clear);
        r.drawLand(cmd, frame, s, .clear);
        dev.CmdEndRendering(cmd);
        vk.barrier(cmd, r.hdr.handle, r.hdr.format, general, general);
        vk.barrier(cmd, r.far.handle, r.far.format, general, general);
        r.mark(cmd, clock + 3);

        r.push(cmd, .{ .frame = t.frame.address });
        if (r.gpu.strong) r.compute(cmd, p.air, (r.drawn[0] / 2 + 8) / 8, (r.drawn[1] / 2 + 8) / 8);
        for (r.glow, 0..) |i, size| {
            r.push(cmd, .{ .frame = t.frame.address, .joints = @intCast(size) });
            r.compute(cmd, p.glow, (i.width + 7) / 8, (i.height + 7) / 8);
        }
        r.compute(cmd, p.adapt, 1, 1);
        r.compute(cmd, p.finish, (r.width + 7) / 8, (r.height + 7) / 8);
        vk.barrier(cmd, r.screen.handle, r.screen.format, general, general);
    }
    fn push(r: *Renderer, cmd: c.VkCommandBuffer, what: Push) void {
        dev.CmdPushConstants(cmd, r.layout, c.VK_SHADER_STAGE_ALL, 0, @sizeOf(Push), &what);
    }
    /// Runs a compute shader. What it writes can be used by whatever comes next.
    fn compute(_: *Renderer, cmd: c.VkCommandBuffer, pipeline: c.VkPipeline, x: u32, y: u32) void {
        dev.CmdBindPipeline(cmd, c.VK_PIPELINE_BIND_POINT_COMPUTE, pipeline);
        dev.CmdDispatch(cmd, x, y, 1);
        vk.sync(cmd);
    }

    fn copyToWindow(r: *Renderer, cmd: c.VkCommandBuffer, to: c.VkImage) void {
        const writing = c.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;
        vk.barrier(cmd, to, r.chain_format, c.VK_IMAGE_LAYOUT_UNDEFINED, writing);
        const area = [2]c.VkOffset3D{ .{}, .{ .x = @intCast(r.width), .y = @intCast(r.height), .z = 1 } };
        const layer = c.VkImageSubresourceLayers{ .aspectMask = c.VK_IMAGE_ASPECT_COLOR_BIT, .layerCount = 1 };
        const region = c.VkImageBlit2{
            .sType = c.VK_STRUCTURE_TYPE_IMAGE_BLIT_2,
            .srcSubresource = layer,
            .srcOffsets = area,
            .dstSubresource = layer,
            .dstOffsets = area,
        };
        dev.CmdBlitImage2(cmd, &.{
            .sType = c.VK_STRUCTURE_TYPE_BLIT_IMAGE_INFO_2,
            .srcImage = r.screen.handle,
            .srcImageLayout = general,
            .dstImage = to,
            .dstImageLayout = writing,
            .regionCount = 1,
            .pRegions = &region,
        });
        vk.barrier(cmd, to, r.chain_format, writing, c.VK_IMAGE_LAYOUT_PRESENT_SRC_KHR);
    }
    fn send(r: *Renderer, t: *Turn, target: u32) !void {
        const g = &r.gpu;
        const windowed: u32 = if (r.window != null) 1 else 0;
        const wait = c.VkSemaphoreSubmitInfo{
            .sType = c.VK_STRUCTURE_TYPE_SEMAPHORE_SUBMIT_INFO,
            .semaphore = t.acquired,
            .stageMask = c.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT,
        };
        const signal = c.VkSemaphoreSubmitInfo{
            .sType = c.VK_STRUCTURE_TYPE_SEMAPHORE_SUBMIT_INFO,
            .semaphore = r.chain_ready[target],
            .stageMask = c.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT,
        };
        const work = c.VkCommandBufferSubmitInfo{ .sType = c.VK_STRUCTURE_TYPE_COMMAND_BUFFER_SUBMIT_INFO, .commandBuffer = t.cmd };
        const submit = c.VkSubmitInfo2{
            .sType = c.VK_STRUCTURE_TYPE_SUBMIT_INFO_2,
            .waitSemaphoreInfoCount = windowed,
            .pWaitSemaphoreInfos = &wait,
            .commandBufferInfoCount = 1,
            .pCommandBufferInfos = &work,
            .signalSemaphoreInfoCount = windowed,
            .pSignalSemaphoreInfos = &signal,
        };
        try vk.check(dev.QueueSubmit2(g.queue, 1, &submit, t.done));
        if (r.window != null) vk.check(vk.win.QueuePresentKHR(g.queue, &.{
            .sType = c.VK_STRUCTURE_TYPE_PRESENT_INFO_KHR,
            .waitSemaphoreCount = 1,
            .pWaitSemaphores = &r.chain_ready[target],
            .swapchainCount = 1,
            .pSwapchains = &r.chain,
            .pImageIndices = &target,
        })) catch |e| {
            if (e != error.OutOfDate) return e;
            r.chain_old = true;
        };
    }

    /// Aims a little below 60 pictures a second. Changes slowly, so it is never seen as a jump.
    fn keepUp(r: *Renderer) void {
        r.smooth_ms = if (r.smooth_ms == 0) r.gpu_ms else r.smooth_ms * 0.9 + r.gpu_ms * 0.1;
        if (r.steady or r.count < 20 or r.count % 10 != 0) return;
        const wish = r.scale * @sqrt(14 / @max(r.smooth_ms, 0.1));
        if (r.smooth_ms > 15.5) r.scale = @max(0.5, @max(wish, r.scale - 0.08));
        if (r.smooth_ms < 12) r.scale = @min(1, @min(wish, r.scale + 0.02));
    }
    fn drawLand(r: *Renderer, cmd: c.VkCommandBuffer, frame: *const Frame, s: *const kit.Shared, which: Which) void {
        const l = if (r.land) |*l| l else return;
        const p = r.pipelines;
        dev.CmdBindPipeline(cmd, c.VK_PIPELINE_BIND_POINT_GRAPHICS, switch (which) {
            .shadow => p.land_shadow,
            .solid => p.land,
            .clear => p.land_clear,
            .line => return,
        });
        l.each(s.grid, which == .clear, view.View{ .frame = frame, .shadow = which == .shadow }, struct {
            cmd: c.VkCommandBuffer,
            pub fn page(d: @This(), first: u32, count: u32) void {
                dev.CmdDraw(d.cmd, count, 1, first, 0);
            }
        }{ .cmd = cmd });
    }
    fn drawMap(r: *Renderer, cmd: c.VkCommandBuffer, pipeline: c.VkPipeline, only_solid: bool) void {
        const m = r.map orelse return;
        dev.CmdBindPipeline(cmd, c.VK_PIPELINE_BIND_POINT_GRAPHICS, pipeline);
        dev.CmdBindIndexBuffer(cmd, m.indices.handle, 0, c.VK_INDEX_TYPE_UINT32);
        // The shader finds the material through the instance number.
        for (m.parts) |p| if (!only_solid or m.kinds[p.material].kind != fence) dev.CmdDrawIndexed(cmd, p.count, 1, p.first, 0, p.material);
    }
    fn mark(r: *Renderer, cmd: c.VkCommandBuffer, which: u32) void {
        dev.CmdWriteTimestamp2(cmd, c.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT, r.clocks, which);
    }
    fn begin(r: *Renderer, cmd: c.VkCommandBuffer, width: u32, height: u32, color: ?vk.Image, depth: vk.Image, resolve: ?vk.Image, clear: f32) void {
        var a = c.VkRenderingAttachmentInfo{
            .sType = c.VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO,
            .imageLayout = general,
            .loadOp = c.VK_ATTACHMENT_LOAD_OP_DONT_CARE,
            .storeOp = c.VK_ATTACHMENT_STORE_OP_STORE,
        };
        if (color) |i| a.imageView = i.view;
        if (resolve) |i| {
            a.resolveMode = c.VK_RESOLVE_MODE_AVERAGE_BIT;
            a.resolveImageView = i.view;
            a.resolveImageLayout = general;
            a.storeOp = c.VK_ATTACHMENT_STORE_OP_DONT_CARE;
        }
        var d = c.VkRenderingAttachmentInfo{
            .sType = c.VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO,
            .imageView = depth.view,
            .imageLayout = general,
            .loadOp = c.VK_ATTACHMENT_LOAD_OP_CLEAR,
            .storeOp = if (color == null) c.VK_ATTACHMENT_STORE_OP_STORE else c.VK_ATTACHMENT_STORE_OP_DONT_CARE,
            .clearValue = .{ .depthStencil = .{ .depth = clear } },
        };
        // The finishing passes want to know how far away things are.
        if (color != null) {
            d.resolveMode = c.VK_RESOLVE_MODE_SAMPLE_ZERO_BIT;
            d.resolveImageView = r.far.view;
            d.resolveImageLayout = general;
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

    /// Reads back the newest frame as rows of red, green, blue, alpha. The caller frees it.
    pub fn picture(r: *Renderer, gpa: std.mem.Allocator) ![]u8 {
        const g = &r.gpu;
        _ = dev.DeviceWaitIdle(g.device);
        const b = try g.buffer(@as(usize, r.width) * r.height * 4, true);
        defer g.freeBuffer(b);
        const t = &r.turns[r.count % ahead];
        t.used = false;
        try vk.check(dev.ResetCommandPool(g.device, t.pool, 0));
        try vk.check(dev.BeginCommandBuffer(t.cmd, &.{ .sType = c.VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO }));
        const region = c.VkBufferImageCopy2{
            .sType = c.VK_STRUCTURE_TYPE_BUFFER_IMAGE_COPY_2,
            .imageSubresource = .{ .aspectMask = c.VK_IMAGE_ASPECT_COLOR_BIT, .layerCount = 1 },
            .imageExtent = .{ .width = r.width, .height = r.height, .depth = 1 },
        };
        dev.CmdCopyImageToBuffer2(t.cmd, &.{
            .sType = c.VK_STRUCTURE_TYPE_COPY_IMAGE_TO_BUFFER_INFO_2,
            .srcImage = r.screen.handle,
            .srcImageLayout = general,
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
        dev.CmdPipelineBarrier2(t.cmd, &.{ .sType = c.VK_STRUCTURE_TYPE_DEPENDENCY_INFO, .memoryBarrierCount = 1, .pMemoryBarriers = &visible });
        try vk.check(dev.EndCommandBuffer(t.cmd));
        const work = c.VkCommandBufferSubmitInfo{ .sType = c.VK_STRUCTURE_TYPE_COMMAND_BUFFER_SUBMIT_INFO, .commandBuffer = t.cmd };
        try vk.check(dev.QueueSubmit2(g.queue, 1, &.{
            .sType = c.VK_STRUCTURE_TYPE_SUBMIT_INFO_2,
            .commandBufferInfoCount = 1,
            .pCommandBufferInfos = &work,
        }, null));
        _ = dev.DeviceWaitIdle(g.device);
        return gpa.dupe(u8, b.bytes);
    }
};
