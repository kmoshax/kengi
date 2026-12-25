//! Every way of drawing: which shaders run, and how what they draw is mixed with what is there.
const std = @import("std");
const vk = @import("vulkan");
const depth_format = @import("targets.zig").depth_format;
const hdr_format = @import("targets.zig").hdr_format;
const c = vk.c;
const device = vk.device;

/// One pipeline for each of the `ways`, all made from one file of shaders. They are made again when it changes.
pub fn Pipelines(comptime file: []const u8, comptime ways: anytype) type {
    return struct {
        const Self = @This();
        pub const Way = std.meta.FieldEnum(@TypeOf(ways));
        const All = std.EnumArray(Way, c.VkPipeline);

        all: All = .initFill(null),
        /// When the shaders in use were compiled.
        compiled: i96 = 0,

        pub fn init(workshop: *const Workshop) !Self {
            var self: Self = .{};
            const code = try self.readNew(workshop) orelse return error.NoShaders;
            defer workshop.gpa.free(code);
            self.all = try make(workshop, code);
            return self;
        }

        pub fn free(self: Self, gpu: *const vk.Gpu) void {
            freeAll(self.all, gpu);
        }

        pub fn get(self: *const Self, way: Way) c.VkPipeline {
            return self.all.get(way);
        }

        /// Takes over newly compiled shaders. If they do not work, the old ones stay in use.
        pub fn refresh(self: *Self, workshop: *const Workshop) void {
            const code = (self.readNew(workshop) catch return) orelse return;
            defer workshop.gpa.free(code);
            const new = make(workshop, code) catch |reason| {
                std.log.err("the new shaders in {s} do not work ({t}), keeping the old ones", .{ file, reason });
                return;
            };
            workshop.gpu.waitUntilIdle();
            freeAll(self.all, workshop.gpu);
            self.all = new;
        }

        /// Nothing when the file is the same as last time, or not complete yet.
        fn readNew(self: *Self, workshop: *const Workshop) !?[]align(4) const u8 {
            var name: [512]u8 = undefined;
            const path = try std.fmt.bufPrint(&name, "{s}/{s}.spv", .{ workshop.folder, file });
            const compiled = (try std.Io.Dir.cwd().statFile(workshop.io, path, .{})).mtime.nanoseconds;
            if (compiled == self.compiled) return null;

            const code = try std.Io.Dir.cwd().readFileAllocOptions(workshop.io, path, workshop.gpa, .unlimited, .@"4", null);
            if (!isComplete(code)) {
                workshop.gpa.free(code);
                return null;
            }
            self.compiled = compiled;
            return code;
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
        var pipeline: c.VkPipeline = null;
        try vk.check(device.CreateComputePipelines(self.gpu.device, null, 1, &.{
            .sType = c.VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO,
            .stage = stage(module, wanted.shader, c.VK_SHADER_STAGE_COMPUTE_BIT),
            .layout = self.layout,
        }, null, &pipeline));
        return pipeline;
    }

    fn drawing(self: *const Workshop, module: c.VkShaderModule, wanted: Drawing) !c.VkPipeline {
        const stages = [_]c.VkPipelineShaderStageCreateInfo{
            stage(module, wanted.vertex, c.VK_SHADER_STAGE_VERTEX_BIT),
            stage(module, wanted.pixel orelse wanted.vertex, c.VK_SHADER_STAGE_FRAGMENT_BIT),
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

fn stage(module: c.VkShaderModule, name: [*:0]const u8, kind: u32) c.VkPipelineShaderStageCreateInfo {
    return .{ .sType = c.VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, .stage = kind, .module = module, .pName = name };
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
