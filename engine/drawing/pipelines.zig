//! Every way of drawing: which shaders run, and how what they draw is mixed with what is there.
const std = @import("std");
const shaders = @import("shaders");
const vk = @import("vulkan");
const c = vk.c;
const device = vk.device;

/// The images that are drawn to.
pub const hdr_format = c.VK_FORMAT_R16G16B16A16_SFLOAT;
pub const depth_format = c.VK_FORMAT_D32_SFLOAT;

/// One pipeline for each of the `ways`, all made from one file of shaders. They are made again when it changes.
pub fn Pipelines(comptime file: []const u8, comptime ways: anytype) type {
    return struct {
        const Self = @This();
        pub const Way = std.meta.FieldEnum(@TypeOf(ways));
        const All = std.EnumArray(Way, c.VkPipeline);

        /// Nothing before the first `refresh`.
        all: All = .initFill(null),
        /// When the shaders in use were compiled, and for which pieces they were made.
        compiled: i96 = 0,
        uses: Uses = undefined,

        pub fn free(self: Self, gpu: *const vk.Gpu) void {
            freeAll(self.all, gpu);
        }

        pub fn get(self: *const Self, way: Way) c.VkPipeline {
            return self.all.get(way);
        }

        /// Makes them when there are none, when their shaders were compiled again, and when other pieces are in the world.
        /// New shaders that do not work are left aside, and the old ones stay in use.
        pub fn refresh(self: *Self, workshop: *const Workshop) !void {
            const is_first = self.compiled == 0;
            var name: [512]u8 = undefined;
            const path = try std.fmt.bufPrint(&name, "{s}/{s}.spv", .{ workshop.folder, file });
            const about = std.Io.Dir.cwd().statFile(workshop.io, path, .{}) catch |reason| return if (is_first) reason else {};

            const compiled = about.mtime.nanoseconds;
            const is_current = compiled == self.compiled and std.mem.eql(u32, &workshop.uses, &self.uses);
            if (is_current) return;

            const code = try std.Io.Dir.cwd().readFileAllocOptions(workshop.io, path, workshop.gpa, .unlimited, .@"4", null);
            defer workshop.gpa.free(code);
            if (!isComplete(code)) return if (is_first) error.NoShaders else {};

            self.compiled = compiled;
            self.uses = workshop.uses;
            const new = make(workshop, code) catch |reason| {
                if (is_first) return reason;
                std.log.err("the new shaders in {s} do not work ({t}), keeping the old ones", .{ file, reason });
                return;
            };
            workshop.gpu.waitUntilIdle();
            freeAll(self.all, workshop.gpu);
            self.all = new;
        }

        fn make(workshop: *const Workshop, code: []align(4) const u8) !All {
            const module = try workshop.load(code);
            defer workshop.unload(module);

            var all: All = .initFill(null);
            errdefer freeAll(all, workshop.gpu);
            inline for (comptime std.enums.values(Way)) |way| all.set(way, try workshop.make(module, @field(ways, @tagName(way))));
            return all;
        }

        fn freeAll(all: All, gpu: *const vk.Gpu) void {
            for (all.values) |pipeline| device.DestroyPipeline(gpu.device, pipeline, null);
        }
    };
}

fn isComplete(code: []const u8) bool {
    const spirv = 0x07230203;
    return code.len >= 20 and code.len % 4 == 0 and std.mem.readInt(u32, code[0..4], .little) == spirv;
}

/// For each piece whether it is in the world, by its place in the list.
const Uses = [shaders.piece_places]u32;

pub const Computing = struct { shader: [*:0]const u8 };

pub const Drawing = struct {
    vertex: [*:0]const u8,
    /// Without one, only depth is drawn.
    pixel: ?[*:0]const u8 = null,
    shadow: bool = false,
    /// Lets through what is behind it.
    clear: bool = false,
    writes_depth: bool = true,
    /// Which sides of a triangle are drawn is chosen while drawing.
    picks_sides: bool = false,
};

/// What it takes to make pipelines.
pub const Workshop = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    /// Where the compiled shaders are.
    folder: []const u8,
    gpu: *vk.Gpu,
    layout: c.VkPipelineLayout,
    samples: u32,
    uses: Uses = @splat(0),

    fn load(self: *const Workshop, code: []align(4) const u8) !c.VkShaderModule {
        var module: c.VkShaderModule = null;
        try vk.check(device.CreateShaderModule(self.gpu.device, &.{
            .sType = c.VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO,
            .codeSize = code.len,
            .pCode = @ptrCast(code.ptr),
        }, null, &module));
        return module;
    }

    fn unload(self: *const Workshop, module: c.VkShaderModule) void {
        device.DestroyShaderModule(self.gpu.device, module, null);
    }

    fn make(self: *const Workshop, module: c.VkShaderModule, way: anytype) !c.VkPipeline {
        return switch (@TypeOf(way)) {
            Computing => self.computing(module, way),
            Drawing => self.drawing(module, way),
            else => @compileError("a way is a Drawing or a Computing"),
        };
    }

    fn computing(self: *const Workshop, module: c.VkShaderModule, wanted: Computing) !c.VkPipeline {
        const constants = Constants.of(&self.uses);
        var pipeline: c.VkPipeline = null;
        try vk.check(device.CreateComputePipelines(self.gpu.device, null, 1, &.{
            .sType = c.VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO,
            .stage = stage(module, wanted.shader, c.VK_SHADER_STAGE_COMPUTE_BIT, &constants),
            .layout = self.layout,
        }, null, &pipeline));
        return pipeline;
    }

    fn drawing(self: *const Workshop, module: c.VkShaderModule, wanted: Drawing) !c.VkPipeline {
        const constants = Constants.of(&self.uses);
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
            .rasterizationSamples = if (wanted.shadow) 1 else self.samples,
        };
        const rasterization = rasterizationOf(wanted);
        const depth = depthOf(wanted);
        const mixing = mixingOf(wanted);
        const blend = c.VkPipelineColorBlendStateCreateInfo{
            .sType = c.VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO,
            .attachmentCount = if (wanted.shadow) 0 else 1,
            .pAttachments = &mixing,
        };
        const color_format: c.VkFormat = hdr_format;
        const targets = c.VkPipelineRenderingCreateInfo{
            .sType = c.VK_STRUCTURE_TYPE_PIPELINE_RENDERING_CREATE_INFO,
            .colorAttachmentCount = if (wanted.shadow) 0 else 1,
            .pColorAttachmentFormats = &color_format,
            .depthAttachmentFormat = depth_format,
        };

        var pipeline: c.VkPipeline = null;
        try vk.check(device.CreateGraphicsPipelines(self.gpu.device, null, 1, &.{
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

/// Numbers that are set while a pipeline is made. The driver then leaves out the code of every piece that is not used.
const Constants = struct {
    const places: [shaders.piece_places]c.VkSpecializationMapEntry = made: {
        var all: [shaders.piece_places]c.VkSpecializationMapEntry = undefined;
        for (&all, 0..) |*entry, place| entry.* = .{ .constantID = place, .offset = place * @sizeOf(u32), .size = @sizeOf(u32) };
        break :made all;
    };

    fn of(uses: *const Uses) c.VkSpecializationInfo {
        return .{ .mapEntryCount = places.len, .pMapEntries = &places, .dataSize = @sizeOf(Uses), .pData = uses };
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
        .depthTestEnable = 1,
        .depthWriteEnable = @intFromBool(wanted.writes_depth and !wanted.clear),
        .depthCompareOp = if (wanted.shadow) c.VK_COMPARE_OP_LESS_OR_EQUAL else c.VK_COMPARE_OP_GREATER_OR_EQUAL,
    };
}

fn mixingOf(wanted: Drawing) c.VkPipelineColorBlendAttachmentState {
    const all_colors = c.VK_COLOR_COMPONENT_R_BIT | c.VK_COLOR_COMPONENT_G_BIT | c.VK_COLOR_COMPONENT_B_BIT | c.VK_COLOR_COMPONENT_A_BIT;
    return .{
        .colorWriteMask = if (wanted.pixel == null) 0 else all_colors,
        .blendEnable = @intFromBool(wanted.clear),
        .srcColorBlendFactor = c.VK_BLEND_FACTOR_SRC_ALPHA,
        .dstColorBlendFactor = c.VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA,
        .srcAlphaBlendFactor = c.VK_BLEND_FACTOR_ZERO,
        .dstAlphaBlendFactor = c.VK_BLEND_FACTOR_ONE,
    };
}
