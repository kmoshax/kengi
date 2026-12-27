const shaders = @import("shaders");
const vk = @import("vulkan");
const drawing = @import("drawing");

/// Which lamps reach the places around the eye. It is found out anew for each picture.
pub const LampCells = struct {
    pipelines: Pipelines = .{},
    lists: vk.Buffer(shaders.LampList),
    nodes: vk.Buffer(shaders.LampNode),

    const Pipelines = drawing.Pipelines("lamps", .{
        .forget = drawing.Computing{ .shader = "forgetLamps" },
        .sort = drawing.Computing{ .shader = "sortLamps" },
    });

    pub fn init(gpu: *vk.Gpu) !LampCells {
        return .{ .lists = try .init(gpu, shaders.lamp_cells + 1, .gpu), .nodes = try .init(gpu, shaders.lamp_nodes, .gpu) };
    }

    pub fn free(self: LampCells, gpu: *vk.Gpu) void {
        self.pipelines.free(gpu);
        self.lists.free(gpu);
        self.nodes.free(gpu);
    }

    pub fn describe(self: *const LampCells, frame: *shaders.Frame) void {
        frame.lamp_lists = self.lists.address;
        frame.lamp_nodes = self.nodes.address;
    }

    pub fn compute(self: *const LampCells, commands: vk.c.VkCommandBuffer, lamp_count: u32) void {
        const together = 64;
        vk.compute(commands, self.pipelines.get(.forget), shaders.lamp_cells / together + 1, 1);
        if (lamp_count > 0) vk.compute(commands, self.pipelines.get(.sort), lamp_count, shaders.lamp_cell_sizes);
    }
};
