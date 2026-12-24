//! Every way of drawing: which shaders run, and how what they draw is mixed with what is there.
const std = @import("std");
const vk = @import("vulkan");
const c = vk.c;
const dev = &vk.dev;

pub const hdr_format = c.VK_FORMAT_R16G16B16A16_SFLOAT;
pub const depth_format = c.VK_FORMAT_D32_SFLOAT;

/// What of the world is drawn: into the shadow map, or what is solid, outlined or see-through.
pub const Which = enum { shadow, solid, line, clear };

/// Depth goes from 1 near the eye to 0 far away, but the other way round in the shadow map.
const toward = c.VK_COMPARE_OP_GREATER_OR_EQUAL;

pub const Pipelines = struct {
    box: c.VkPipeline = null,
    box_shadow: c.VkPipeline = null,
    map: c.VkPipeline = null,
    /// Only the depth of the map, before anything costly runs.
    map_first: c.VkPipeline = null,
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

    pub fn init(d: c.VkDevice, layout: c.VkPipelineLayout, samples: u32, code: []align(4) const u8) !Pipelines {
        var module: c.VkShaderModule = null;
        try vk.check(dev.CreateShaderModule(d, &.{
            .sType = c.VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO,
            .codeSize = code.len,
            .pCode = @ptrCast(code.ptr),
        }, null, &module));
        defer dev.DestroyShaderModule(d, module, null);
        const make: Maker = .{ .device = d, .layout = layout, .samples = samples, .module = module };
        var p: Pipelines = .{};
        errdefer p.free(d);
        p.box = try make.raster(.{ .vertex = "boxVertex", .pixel = "boxPixel" });
        p.box_shadow = try make.raster(.{ .vertex = "boxShadowVertex", .shadow = true });
        p.map = try make.raster(.{ .vertex = "meshVertex", .pixel = "meshPixel" });
        p.map_first = try make.raster(.{ .vertex = "meshVertex" });
        p.map_shadow = try make.raster(.{ .vertex = "meshShadowVertex", .shadow = true });
        p.land = try make.raster(.{ .vertex = "landVertex", .pixel = "landPixel" });
        p.land_clear = try make.raster(.{ .vertex = "landVertex", .pixel = "landClearPixel", .clear = true });
        p.land_shadow = try make.raster(.{ .vertex = "landShadowVertex", .shadow = true });
        p.doll = try make.raster(.{ .vertex = "dollVertex", .pixel = "dollPixel", .sides = true });
        p.doll_clear = try make.raster(.{ .vertex = "dollVertex", .pixel = "dollClearPixel", .sides = true, .clear = true });
        p.doll_line = try make.raster(.{ .vertex = "dollLineVertex", .pixel = "dollLinePixel", .sides = true });
        p.doll_shadow = try make.raster(.{ .vertex = "dollShadowVertex", .sides = true, .shadow = true });
        p.sky = try make.raster(.{ .vertex = "skyVertex", .pixel = "skyPixel", .write_depth = false });
        p.probes = try make.compute("updateProbes");
        p.air = try make.compute("air");
        p.glow = try make.compute("glow");
        p.adapt = try make.compute("adapt");
        p.finish = try make.compute("finish");
        return p;
    }

    pub fn free(self: Pipelines, d: c.VkDevice) void {
        inline for (comptime std.meta.fieldNames(Pipelines)) |name| dev.DestroyPipeline(d, @field(self, name), null);
    }
};

const Raster = struct {
    vertex: [*:0]const u8,
    /// Without one, only depth is drawn.
    pixel: ?[*:0]const u8 = null,
    shadow: bool = false,
    /// Lets through what is behind it.
    clear: bool = false,
    write_depth: bool = true,
    /// Which sides are drawn is chosen while drawing.
    sides: bool = false,
};

const Maker = struct {
    device: c.VkDevice,
    layout: c.VkPipelineLayout,
    samples: u32,
    module: c.VkShaderModule,

    fn stage(self: Maker, name: [*:0]const u8, which: u32) c.VkPipelineShaderStageCreateInfo {
        return .{ .sType = c.VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, .stage = which, .module = self.module, .pName = name };
    }

    fn compute(self: Maker, name: [*:0]const u8) !c.VkPipeline {
        const info = c.VkComputePipelineCreateInfo{
            .sType = c.VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO,
            .stage = self.stage(name, c.VK_SHADER_STAGE_COMPUTE_BIT),
            .layout = self.layout,
        };
        var p: c.VkPipeline = null;
        try vk.check(dev.CreateComputePipelines(self.device, null, 1, &info, null, &p));
        return p;
    }

    fn raster(self: Maker, w: Raster) !c.VkPipeline {
        const stages = [_]c.VkPipelineShaderStageCreateInfo{
            self.stage(w.vertex, c.VK_SHADER_STAGE_VERTEX_BIT),
            self.stage(w.pixel orelse w.vertex, c.VK_SHADER_STAGE_FRAGMENT_BIT),
        };
        const empty = c.VkPipelineVertexInputStateCreateInfo{ .sType = c.VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO };
        const triangles = c.VkPipelineInputAssemblyStateCreateInfo{
            .sType = c.VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO,
            .topology = c.VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST,
        };
        const view = c.VkPipelineViewportStateCreateInfo{
            .sType = c.VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO,
            .viewportCount = 1,
            .scissorCount = 1,
        };
        const fill = c.VkPipelineRasterizationStateCreateInfo{
            .sType = c.VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO,
            .lineWidth = 1,
            .depthClampEnable = @intFromBool(w.shadow),
            .depthBiasEnable = @intFromBool(w.shadow),
            .depthBiasConstantFactor = 1,
            .depthBiasSlopeFactor = 1.5,
        };
        const many = c.VkPipelineMultisampleStateCreateInfo{
            .sType = c.VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO,
            .rasterizationSamples = if (w.shadow) 1 else self.samples,
        };
        const test_depth = c.VkPipelineDepthStencilStateCreateInfo{
            .sType = c.VK_STRUCTURE_TYPE_PIPELINE_DEPTH_STENCIL_STATE_CREATE_INFO,
            .depthTestEnable = 1,
            .depthWriteEnable = @intFromBool(w.write_depth and !w.clear),
            .depthCompareOp = if (w.shadow) c.VK_COMPARE_OP_LESS_OR_EQUAL else toward,
        };
        const attachment = c.VkPipelineColorBlendAttachmentState{
            .colorWriteMask = if (w.pixel == null) 0 else 15,
            .blendEnable = @intFromBool(w.clear),
            .srcColorBlendFactor = c.VK_BLEND_FACTOR_SRC_ALPHA,
            .dstColorBlendFactor = c.VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA,
            .srcAlphaBlendFactor = c.VK_BLEND_FACTOR_ZERO,
            .dstAlphaBlendFactor = c.VK_BLEND_FACTOR_ONE,
        };
        const blend = c.VkPipelineColorBlendStateCreateInfo{
            .sType = c.VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO,
            .attachmentCount = if (w.shadow) 0 else 1,
            .pAttachments = &attachment,
        };
        const moving = [_]c.VkDynamicState{ c.VK_DYNAMIC_STATE_VIEWPORT, c.VK_DYNAMIC_STATE_SCISSOR, c.VK_DYNAMIC_STATE_CULL_MODE };
        const dynamic = c.VkPipelineDynamicStateCreateInfo{
            .sType = c.VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO,
            .dynamicStateCount = if (w.sides) 3 else 2,
            .pDynamicStates = &moving,
        };
        const color: c.VkFormat = hdr_format;
        const targets = c.VkPipelineRenderingCreateInfo{
            .sType = c.VK_STRUCTURE_TYPE_PIPELINE_RENDERING_CREATE_INFO,
            .colorAttachmentCount = if (w.shadow) 0 else 1,
            .pColorAttachmentFormats = &color,
            .depthAttachmentFormat = depth_format,
        };
        const info = c.VkGraphicsPipelineCreateInfo{
            .sType = c.VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO,
            .pNext = &targets,
            .stageCount = if (w.pixel == null) 1 else 2,
            .pStages = &stages,
            .pVertexInputState = &empty,
            .pInputAssemblyState = &triangles,
            .pViewportState = &view,
            .pRasterizationState = &fill,
            .pMultisampleState = &many,
            .pDepthStencilState = &test_depth,
            .pColorBlendState = &blend,
            .pDynamicState = &dynamic,
            .layout = self.layout,
        };
        var p: c.VkPipeline = null;
        try vk.check(dev.CreateGraphicsPipelines(self.device, null, 1, &info, null, &p));
        return p;
    }
};
