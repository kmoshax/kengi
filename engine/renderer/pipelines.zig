//! Every way of drawing: which shaders run, and how what they draw is mixed with what is there.
const std = @import("std");
const vk = @import("vulkan");
const depth_format = @import("targets.zig").depth_format;
const hdr_format = @import("targets.zig").hdr_format;
const c = vk.c;
const device = vk.device;

pub const Pipelines = struct {
    box: c.VkPipeline = null,
    box_shadow: c.VkPipeline = null,
    map: c.VkPipeline = null,
    map_depth: c.VkPipeline = null,
    map_shadow: c.VkPipeline = null,
    land: c.VkPipeline = null,
    land_clear: c.VkPipeline = null,
    land_shadow: c.VkPipeline = null,
    doll: c.VkPipeline = null,
    doll_clear: c.VkPipeline = null,
    doll_line: c.VkPipeline = null,
    doll_shadow: c.VkPipeline = null,
    sky: c.VkPipeline = null,

    probes: c.VkPipeline = null,
    air: c.VkPipeline = null,
    glow: c.VkPipeline = null,
    adapt: c.VkPipeline = null,
    finish: c.VkPipeline = null,

    pub fn init(handle: c.VkDevice, layout: c.VkPipelineLayout, samples: u32, code: []align(4) const u8) !Pipelines {
        var module: c.VkShaderModule = null;
        try vk.check(device.CreateShaderModule(handle, &.{
            .sType = c.VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO,
            .codeSize = code.len,
            .pCode = @ptrCast(code.ptr),
        }, null, &module));
        defer device.DestroyShaderModule(handle, module, null);

        const maker: Maker = .{ .device = handle, .layout = layout, .samples = samples, .module = module };
        var self: Pipelines = .{};
        errdefer self.free(handle);
        self.box = try maker.drawing(.{ .vertex = "boxVertex", .pixel = "boxPixel" });
        self.box_shadow = try maker.drawing(.{ .vertex = "boxShadowVertex", .shadow = true });
        self.map = try maker.drawing(.{ .vertex = "meshVertex", .pixel = "meshPixel" });
        self.map_depth = try maker.drawing(.{ .vertex = "meshVertex" });
        self.map_shadow = try maker.drawing(.{ .vertex = "meshShadowVertex", .shadow = true });
        self.land = try maker.drawing(.{ .vertex = "landVertex", .pixel = "landPixel" });
        self.land_clear = try maker.drawing(.{ .vertex = "landVertex", .pixel = "landClearPixel", .clear = true });
        self.land_shadow = try maker.drawing(.{ .vertex = "landShadowVertex", .shadow = true });
        self.doll = try maker.drawing(.{ .vertex = "dollVertex", .pixel = "dollPixel", .picks_sides = true });
        self.doll_clear = try maker.drawing(.{ .vertex = "dollVertex", .pixel = "dollClearPixel", .picks_sides = true, .clear = true });
        self.doll_line = try maker.drawing(.{ .vertex = "dollLineVertex", .pixel = "dollLinePixel", .picks_sides = true });
        self.doll_shadow = try maker.drawing(.{ .vertex = "dollShadowVertex", .picks_sides = true, .shadow = true });
        self.sky = try maker.drawing(.{ .vertex = "skyVertex", .pixel = "skyPixel", .writes_depth = false });
        self.probes = try maker.computing("updateProbes");
        self.air = try maker.computing("air");
        self.glow = try maker.computing("glow");
        self.adapt = try maker.computing("adapt");
        self.finish = try maker.computing("finish");
        return self;
    }

    pub fn free(self: Pipelines, handle: c.VkDevice) void {
        inline for (comptime std.meta.fieldNames(Pipelines)) |name| device.DestroyPipeline(handle, @field(self, name), null);
    }
};

const Drawing = struct {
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

const Maker = struct {
    device: c.VkDevice,
    layout: c.VkPipelineLayout,
    samples: u32,
    module: c.VkShaderModule,

    fn stage(self: Maker, name: [*:0]const u8, kind: u32) c.VkPipelineShaderStageCreateInfo {
        return .{ .sType = c.VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, .stage = kind, .module = self.module, .pName = name };
    }

    fn computing(self: Maker, name: [*:0]const u8) !c.VkPipeline {
        var pipeline: c.VkPipeline = null;
        try vk.check(device.CreateComputePipelines(self.device, null, 1, &.{
            .sType = c.VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO,
            .stage = self.stage(name, c.VK_SHADER_STAGE_COMPUTE_BIT),
            .layout = self.layout,
        }, null, &pipeline));
        return pipeline;
    }

    fn drawing(self: Maker, wanted: Drawing) !c.VkPipeline {
        const stages = [_]c.VkPipelineShaderStageCreateInfo{
            self.stage(wanted.vertex, c.VK_SHADER_STAGE_VERTEX_BIT),
            self.stage(wanted.pixel orelse wanted.vertex, c.VK_SHADER_STAGE_FRAGMENT_BIT),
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
        try vk.check(device.CreateGraphicsPipelines(self.device, null, 1, &.{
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
