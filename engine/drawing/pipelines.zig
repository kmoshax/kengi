//! Every way of drawing: which shaders run, and how what they draw is mixed with what is there.
const std = @import("std");
const shaders = @import("shaders");
const vk = @import("vulkan");
const Kept = @import("kept").Kept;
const Compiled = @import("compiled.zig").Compiled;
const spirv = @import("spirv.zig");
const c = vk.c;
const device = vk.device;

/// The images that are drawn to.
pub const hdr_format = c.VK_FORMAT_R16G16B16A16_SFLOAT;
pub const depth_format = c.VK_FORMAT_D32_SFLOAT;
/// The finished picture. Shaders compute the numbers of a screen into it. What is drawn onto it is mixed as light, so then it is seen in
/// another way.
pub const screen_format = c.VK_FORMAT_R8G8B8A8_UNORM;
pub const screen_drawn_format = c.VK_FORMAT_R8G8B8A8_SRGB;
const moved_format = c.VK_FORMAT_R16G16_SFLOAT;
/// What solid things tell about themselves, in the order of `Told` in shaders/seen.slang, and last the light that some send by themselves.
pub const solid_formats = [_]c.VkFormat{
    c.VK_FORMAT_R8G8B8A8_SRGB,
    c.VK_FORMAT_R8G8B8A8_UNORM,
    c.VK_FORMAT_R16G16_SNORM,
    moved_format,
    hdr_format,
};

/// What clear things are drawn to: light, and how they moved.
pub const clear_formats = [_]c.VkFormat{ hdr_format, moved_format };

const MakeError = @typeInfo(@typeInfo(@TypeOf(vk.check)).@"fn".return_type.?).error_union.error_set || std.Io.Cancelable || error{ NoShaders, OutOfMemory };

/// One pipeline for each of the `ways`, all made from one file of shaders. When it changes, new ones are made beside the pictures
/// that go on, and are used as soon as they are done.
pub fn Pipelines(comptime file: []const u8, comptime ways: anytype) type {
    return struct {
        const Self = @This();
        pub const Way = std.meta.FieldEnum(@TypeOf(ways));
        const All = std.EnumArray(Way, c.VkPipeline);

        /// Nothing before the first ones are done.
        all: ?All = null,
        making: ?*Making = null,
        /// When the newest shaders were compiled, and what was put into them.
        compiled: i96 = 0,
        constants: Constants = undefined,
        /// The same, before those were left out that these shaders do not read.
        wanted: ?Constants = null,

        /// Whoever is still drawing with them may finish.
        pub fn free(self: Self, gpu: *vk.Gpu) void {
            if (self.making) |making| if (making.end()) |new| freeAll(new, gpu) else |_| {};
            if (self.all) |all| freeAll(all, gpu);
        }

        pub fn get(self: *const Self, way: Way) c.VkPipeline {
            return self.all.?.get(way);
        }

        /// Takes what is done, and begins to make new ones when there are none, when their shaders were compiled again, and when
        /// other pieces are in the world. New shaders that do not work are left aside, and the old ones stay in use.
        pub fn refresh(self: *Self, workshop: *const Workshop) !void {
            try self.takeFinished(workshop);
            if (self.making == null) try self.begin(workshop);

            workshop.progress.all += 1;
            if (self.making != null) workshop.progress.making += 1;
            if (self.all == null) workshop.progress.missing += 1;
        }

        fn takeFinished(self: *Self, workshop: *const Workshop) !void {
            const making = self.making orelse return;
            if (!making.is_done.load(.acquire)) return;
            self.making = null;
            const new = making.end() catch |reason| {
                if (self.all == null) return reason;
                std.log.err("the new shaders in {s} do not work ({t}), keeping the old ones", .{ file, reason });
                return;
            };
            if (self.all) |old| freeAll(old, workshop.gpu);
            self.all = new;
        }

        fn begin(self: *Self, workshop: *const Workshop) !void {
            const is_first = self.all == null;
            var name: [512]u8 = undefined;
            const path = try std.fmt.bufPrint(&name, "{s}/{s}.spv", .{ workshop.folder, file });
            const about = std.Io.Dir.cwd().statFile(workshop.io, path, .{}) catch |reason| return if (is_first) reason else {};

            const compiled = about.mtime.nanoseconds;
            const is_same_file = compiled == self.compiled;
            if (is_same_file and std.meta.eql(self.wanted, workshop.constants)) return;

            const code = try std.Io.Dir.cwd().readFileAllocOptions(workshop.io, path, workshop.gpa, .unlimited, .@"4", null);
            errdefer workshop.gpa.free(code);
            // Somebody may still be writing it.
            const constants = workshop.constants.readBy(code) catch |reason| {
                if (is_first) return reason;
                workshop.gpa.free(code);
                return;
            };
            self.wanted = workshop.constants;
            if (is_same_file and std.meta.eql(constants, self.constants)) return workshop.gpa.free(code);

            self.compiled = compiled;
            self.constants = constants;
            self.making = try .start(workshop, constants, code);
        }

        /// The compiler of the driver may take as long as many pictures.
        const Making = struct {
            workshop: Workshop,
            code: []align(4) const u8,
            work: std.Io.Future(void),
            is_done: std.atomic.Value(bool) = .init(false),
            result: MakeError!All = undefined,

            fn start(workshop: *const Workshop, constants: Constants, code: []align(4) const u8) !*Making {
                const self = try workshop.gpa.create(Making);
                errdefer workshop.gpa.destroy(self);
                self.* = .{ .workshop = workshop.*, .code = code, .work = undefined };
                self.workshop.constants = constants;
                self.work = try workshop.io.concurrent(run, .{self});
                return self;
            }

            fn run(self: *Making) void {
                self.result = make(&self.workshop, self.code);
                self.is_done.store(true, .release);
            }

            fn end(self: *Making) MakeError!All {
                self.work.await(self.workshop.io);
                defer self.workshop.gpa.destroy(self);
                self.workshop.gpa.free(self.code);
                return self.result;
            }
        };

        /// All of them at the same time.
        fn make(workshop: *const Workshop, code: []align(4) const u8) MakeError!All {
            const compiled: Compiled = try .open(workshop.kept, workshop.gpu, code, workshop.constants);
            defer compiled.close(workshop.gpu);

            var results: std.EnumArray(Way, MakeError!c.VkPipeline) = .initFill(null);
            var group: std.Io.Group = .init;
            inline for (comptime std.enums.values(Way)) |way| group.async(workshop.io, Maker(way).makeInto, .{ workshop, code, compiled.cache, results.getPtr(way) });
            try group.await(workshop.io);

            var all: All = .initFill(null);
            for (results.values, &all.values) |result, *pipeline| pipeline.* = result catch null;
            for (results.values) |result| _ = result catch |reason| {
                for (all.values) |pipeline| device.DestroyPipeline(workshop.gpu.device, pipeline, null);
                return reason;
            };
            // They work, so it is no harm when they have to be made again.
            compiled.save(workshop.gpu) catch {};
            return all;
        }

        fn Maker(comptime way: Way) type {
            return struct {
                fn makeInto(workshop: *const Workshop, code: []align(4) const u8, cache: c.VkPipelineCache, result: *MakeError!c.VkPipeline) void {
                    result.* = workshop.make(code, cache, @field(ways, @tagName(way)));
                }
            };
        }

        fn freeAll(all: All, gpu: *vk.Gpu) void {
            for (all.values) |pipeline| gpu.leave(.{ .pipeline = pipeline });
        }
    };
}

/// What stays the same while a pipeline is in use. The driver leaves out all code that this makes needless, so a game pays only
/// for the pieces that it uses.
pub const Constants = extern struct {
    /// Whether the GPU has plenty of speed.
    is_strong: u32,
    /// Whether each piece that stops rays is in the world, by its place in the list. Of the others no shader has to know, and the
    /// pipelines stay the same when one of them comes.
    uses: [shaders.piece_places]u32 = @splat(0),

    const entries = made: {
        var all: [@sizeOf(Constants) / @sizeOf(u32)]c.VkSpecializationMapEntry = undefined;
        for (&all, 0..) |*entry, number| entry.* = .{ .constantID = number, .offset = number * @sizeOf(u32), .size = @sizeOf(u32) };
        break :made all;
    };

    /// Without those that a file of shaders never reads, so that it is not made again because of them.
    fn readBy(self: Constants, code: []align(4) const u8) !Constants {
        const is_read = try spirv.constantsIn(code);
        var left = self;
        const numbers: *[entries.len]u32 = @ptrCast(&left);
        for (numbers, 0..) |*number, place| {
            if (!is_read.isSet(place)) number.* = 0;
        }
        return left;
    }

    fn describe(self: *const Constants) c.VkSpecializationInfo {
        return .{ .mapEntryCount = entries.len, .pMapEntries = &entries, .dataSize = @sizeOf(Constants), .pData = self };
    }
};

pub const Computing = struct {
    shader: [*:0]const u8,

    fn entries(self: Computing) [1][]const u8 {
        return .{std.mem.span(self.shader)};
    }
};

/// Something solid does not light itself: its pixels are `Told`, and light comes later, once for each pixel of the picture.
pub const Drawing = struct {
    vertex: [*:0]const u8,
    /// Without one, only depth is drawn.
    pixel: ?[*:0]const u8 = null,
    shadow: bool = false,
    /// Something solid that may send light by itself. Its pixels are `Shining`.
    shines: bool = false,
    /// Lies on something solid, and changes its colour and its normal. Its pixels are `Stain`.
    stains: bool = false,
    /// Lets through what is behind it. Its pixels are light, and how much they hide.
    clear: bool = false,
    /// Lies on the finished picture, over everything. Its colours are already multiplied by how much they hide.
    flat: bool = false,
    /// Something clear that is so quick that no picture may remember it. Its colours are already multiplied by how much they hide.
    passes: bool = false,
    /// Something clear that hides most of what is behind it. Its pixels are `Clear` and tell how it moved.
    moves: bool = false,
    /// Something clear whose nearest part hides all others of it.
    hides_itself: bool = false,
    /// Which sides of a triangle are drawn is chosen while drawing.
    picks_sides: bool = false,

    fn entries(self: Drawing) [2][]const u8 {
        return .{ std.mem.span(self.vertex), std.mem.span(self.pixel orelse self.vertex) };
    }
};

/// How many files of shaders are being made into pipelines, and for how many of them there are no old ones to draw with.
pub const Progress = struct {
    all: u32 = 0,
    making: u32 = 0,
    missing: u32 = 0,

    pub fn share(self: Progress) f32 {
        return 1 - @as(f32, @floatFromInt(self.missing)) / @as(f32, @floatFromInt(@max(1, self.all)));
    }
};

/// What it takes to make pipelines.
pub const Workshop = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    /// Where the compiled shaders are.
    folder: []const u8,
    gpu: *vk.Gpu,
    layout: c.VkPipelineLayout,
    kept: Kept,
    progress: *Progress,
    constants: Constants,

    fn load(self: *const Workshop, file: []align(4) const u8, entries: []const []const u8) MakeError!c.VkShaderModule {
        const code = try spirv.only(self.gpa, file, entries);
        defer self.gpa.free(code);
        var module: c.VkShaderModule = null;
        try vk.check(device.CreateShaderModule(self.gpu.device, &.{
            .sType = c.VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO,
            .codeSize = code.len * @sizeOf(u32),
            .pCode = code.ptr,
        }, null, &module));
        return module;
    }

    fn unload(self: *const Workshop, module: c.VkShaderModule) void {
        device.DestroyShaderModule(self.gpu.device, module, null);
    }

    fn make(self: *const Workshop, file: []align(4) const u8, cache: c.VkPipelineCache, way: anytype) MakeError!c.VkPipeline {
        const module = try self.load(file, &way.entries());
        defer self.unload(module);
        return switch (@TypeOf(way)) {
            Computing => self.computing(module, cache, way),
            Drawing => self.drawing(module, cache, way),
            else => @compileError("a way is a Drawing or a Computing"),
        };
    }

    fn computing(self: *const Workshop, module: c.VkShaderModule, cache: c.VkPipelineCache, wanted: Computing) MakeError!c.VkPipeline {
        const constants = self.constants.describe();
        var pipeline: c.VkPipeline = null;
        try vk.check(device.CreateComputePipelines(self.gpu.device, cache, 1, &.{
            .sType = c.VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO,
            .stage = stage(module, wanted.shader, c.VK_SHADER_STAGE_COMPUTE_BIT, &constants),
            .layout = self.layout,
        }, null, &pipeline));
        return pipeline;
    }

    fn drawing(self: *const Workshop, module: c.VkShaderModule, cache: c.VkPipelineCache, wanted: Drawing) MakeError!c.VkPipeline {
        const constants = self.constants.describe();
        const stages = [_]c.VkPipelineShaderStageCreateInfo{
            stage(module, wanted.vertex, c.VK_SHADER_STAGE_VERTEX_BIT, &constants),
            stage(module, wanted.pixel orelse wanted.vertex, c.VK_SHADER_STAGE_FRAGMENT_BIT, &constants),
        };
        const no_vertex_input = c.VkPipelineVertexInputStateCreateInfo{ .sType = c.VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO };
        const triangles = c.VkPipelineInputAssemblyStateCreateInfo{
            .sType = c.VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO,
            .topology = c.VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST,
        };
        const one_view = c.VkPipelineViewportStateCreateInfo{
            .sType = c.VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO,
            .viewportCount = 1,
            .scissorCount = 1,
        };
        const chosen_later = [_]c.VkDynamicState{ c.VK_DYNAMIC_STATE_VIEWPORT, c.VK_DYNAMIC_STATE_SCISSOR, c.VK_DYNAMIC_STATE_CULL_MODE };
        const dynamic = c.VkPipelineDynamicStateCreateInfo{
            .sType = c.VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO,
            .dynamicStateCount = if (wanted.picks_sides) 3 else 2,
            .pDynamicStates = &chosen_later,
        };
        const samples = c.VkPipelineMultisampleStateCreateInfo{
            .sType = c.VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO,
            .rasterizationSamples = 1,
        };
        const rasterization = rasterizationOf(wanted);
        const depth = depthOf(wanted);
        const formats = formatsOf(wanted);
        const mixing = mixingOf(wanted);
        const blend = c.VkPipelineColorBlendStateCreateInfo{
            .sType = c.VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO,
            .attachmentCount = @intCast(formats.len),
            .pAttachments = &mixing,
        };
        const targets = c.VkPipelineRenderingCreateInfo{
            .sType = c.VK_STRUCTURE_TYPE_PIPELINE_RENDERING_CREATE_INFO,
            .colorAttachmentCount = @intCast(formats.len),
            .pColorAttachmentFormats = formats.ptr,
            .depthAttachmentFormat = if (wanted.flat) c.VK_FORMAT_UNDEFINED else depth_format,
        };

        var pipeline: c.VkPipeline = null;
        try vk.check(device.CreateGraphicsPipelines(self.gpu.device, cache, 1, &.{
            .sType = c.VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO,
            .pNext = &targets,
            .stageCount = if (wanted.pixel == null) 1 else 2,
            .pStages = &stages,
            .pVertexInputState = &no_vertex_input,
            .pInputAssemblyState = &triangles,
            .pViewportState = &one_view,
            .pRasterizationState = &rasterization,
            .pMultisampleState = &samples,
            .pDepthStencilState = &depth,
            .pColorBlendState = &blend,
            .pDynamicState = &dynamic,
            .layout = self.layout,
        }, null, &pipeline));
        return pipeline;
    }
};

fn stage(module: c.VkShaderModule, name: [*:0]const u8, kind: u32, constants: *const c.VkSpecializationInfo) c.VkPipelineShaderStageCreateInfo {
    return .{
        .sType = c.VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO,
        .stage = kind,
        .module = module,
        .pName = name,
        .pSpecializationInfo = constants,
    };
}

fn formatsOf(wanted: Drawing) []const c.VkFormat {
    if (wanted.shadow) return &.{};
    if (wanted.flat) return &.{screen_drawn_format};
    if (wanted.passes) return &.{hdr_format};
    return if (wanted.clear) &clear_formats else &solid_formats;
}

/// Things in the shadow map are moved back a little, so that nothing shades itself.
fn rasterizationOf(wanted: Drawing) c.VkPipelineRasterizationStateCreateInfo {
    return .{
        .sType = c.VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO,
        .lineWidth = 1,
        .depthClampEnable = @intFromBool(wanted.shadow),
        .depthBiasEnable = @intFromBool(wanted.shadow),
        .depthBiasConstantFactor = 1,
        .depthBiasSlopeFactor = 1.5,
    };
}

/// Depth goes from 1 near the eye to 0 far away, but the other way round in the shadow map.
fn depthOf(wanted: Drawing) c.VkPipelineDepthStencilStateCreateInfo {
    return .{
        .sType = c.VK_STRUCTURE_TYPE_PIPELINE_DEPTH_STENCIL_STATE_CREATE_INFO,
        .depthTestEnable = @intFromBool(!wanted.flat),
        .depthWriteEnable = @intFromBool(wanted.hides_itself or !(wanted.clear or wanted.passes or wanted.stains or wanted.flat)),
        .depthCompareOp = if (wanted.shadow) c.VK_COMPARE_OP_LESS_OR_EQUAL else c.VK_COMPARE_OP_GREATER_OR_EQUAL,
    };
}

/// What is clear and what stains is mixed with what is there, and everything else takes its place.
fn mixingOf(wanted: Drawing) [solid_formats.len]c.VkPipelineColorBlendAttachmentState {
    const color = c.VK_COLOR_COMPONENT_R_BIT | c.VK_COLOR_COMPONENT_G_BIT | c.VK_COLOR_COMPONENT_B_BIT;
    const kept: c.VkPipelineColorBlendAttachmentState = .{};
    const new: c.VkPipelineColorBlendAttachmentState = .{ .colorWriteMask = color | c.VK_COLOR_COMPONENT_A_BIT };
    const mixed: c.VkPipelineColorBlendAttachmentState = .{
        .colorWriteMask = color,
        .blendEnable = 1,
        .srcColorBlendFactor = c.VK_BLEND_FACTOR_SRC_ALPHA,
        .dstColorBlendFactor = c.VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA,
    };
    // How open a place is. The rest of what is told there are numbers that cannot be mixed.
    var mixed_open = mixed;
    mixed_open.colorWriteMask = c.VK_COLOR_COMPONENT_B_BIT;

    // What is flat is multiplied already.
    var over = mixed;
    over.srcColorBlendFactor = c.VK_BLEND_FACTOR_ONE;

    // How much of what is behind is hidden adds up, for whoever puts both together.
    var over_nothing = over;
    over_nothing.colorWriteMask |= c.VK_COLOR_COMPONENT_A_BIT;
    over_nothing.srcAlphaBlendFactor = c.VK_BLEND_FACTOR_ONE;
    over_nothing.dstAlphaBlendFactor = c.VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA;

    if (wanted.pixel == null) return @splat(kept);
    if (wanted.passes) return .{ over_nothing, kept, kept, kept, kept };
    if (wanted.flat) return .{ over, kept, kept, kept, kept };
    if (wanted.clear) return .{ mixed, if (wanted.moves) mixed else kept, kept, kept, kept };
    if (wanted.stains) return .{ mixed, mixed_open, mixed, kept, kept };
    return .{ new, new, new, new, if (wanted.shines) new else kept };
}
