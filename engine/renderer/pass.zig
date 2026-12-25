//! Where the things that are drawn next end up: in the shadow map, or in the picture.
const vk = @import("vulkan");
const Targets = @import("targets.zig").Targets;
const c = vk.c;
const device = vk.device;

/// Depth of nothing. In the picture it is 1 near the eye and 0 far away, in the shadow map the other way round.
const nothing_in_shadow = 1;
const nothing_in_view = 0;

/// Only one map, which is a part of the image.
pub fn beginShadows(commands: c.VkCommandBuffer, shadow: vk.Image, area: c.VkRect2D) void {
    const depth = c.VkRenderingAttachmentInfo{
        .sType = c.VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO,
        .imageView = shadow.view,
        .imageLayout = vk.general,
        .loadOp = c.VK_ATTACHMENT_LOAD_OP_CLEAR,
        .storeOp = c.VK_ATTACHMENT_STORE_OP_STORE,
        .clearValue = .{ .depthStencil = .{ .depth = nothing_in_shadow } },
    };
    begin(commands, area, null, &depth);
}

/// The world is drawn at once, or in two parts, so that what is drawn in the second can read the first.
pub const Part = union(enum) { whole, first: Targets.Behind, second };

/// The several samples of a pixel become one at the end. Only a part of the images is used, `size` from their corner.
pub fn beginWorld(commands: c.VkCommandBuffer, targets: *const Targets, size: [2]u32, part: Part) void {
    const begins: c.VkAttachmentLoadOp = if (part == .second) c.VK_ATTACHMENT_LOAD_OP_LOAD else c.VK_ATTACHMENT_LOAD_OP_CLEAR;
    const ends: c.VkAttachmentStoreOp = if (part == .first) c.VK_ATTACHMENT_STORE_OP_STORE else c.VK_ATTACHMENT_STORE_OP_DONT_CARE;
    const color = c.VkRenderingAttachmentInfo{
        .sType = c.VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO,
        .imageView = targets.color.view,
        .imageLayout = vk.general,
        .resolveMode = c.VK_RESOLVE_MODE_AVERAGE_BIT,
        .resolveImageView = if (part == .first) part.first.hdr.view else targets.hdr.view,
        .resolveImageLayout = vk.general,
        .loadOp = if (part == .second) begins else c.VK_ATTACHMENT_LOAD_OP_DONT_CARE,
        .storeOp = ends,
    };
    const depth = c.VkRenderingAttachmentInfo{
        .sType = c.VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO,
        .imageView = targets.depth.view,
        .imageLayout = vk.general,
        .resolveMode = c.VK_RESOLVE_MODE_SAMPLE_ZERO_BIT,
        .resolveImageView = if (part == .first) part.first.far.view else targets.far.view,
        .resolveImageLayout = vk.general,
        .loadOp = begins,
        .storeOp = ends,
        .clearValue = .{ .depthStencil = .{ .depth = nothing_in_view } },
    };
    begin(commands, .{ .extent = .{ .width = size[0], .height = size[1] } }, &color, &depth);
}

pub const Over = enum { picture, black };

/// All of the finished picture.
pub fn beginFlats(commands: c.VkCommandBuffer, screen: vk.Image, over: Over) void {
    const color = c.VkRenderingAttachmentInfo{
        .sType = c.VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO,
        .imageView = screen.drawn_view,
        .imageLayout = vk.general,
        .loadOp = if (over == .black) c.VK_ATTACHMENT_LOAD_OP_CLEAR else c.VK_ATTACHMENT_LOAD_OP_LOAD,
        .storeOp = c.VK_ATTACHMENT_STORE_OP_STORE,
        .clearValue = .{ .color = .{ .float32 = .{ 0, 0, 0, 1 } } },
    };
    begin(commands, .{ .extent = .{ .width = screen.width, .height = screen.height } }, &color, null);
}

/// What was drawn can be read from now on.
pub fn end(commands: c.VkCommandBuffer, written: []const vk.Image) void {
    device.CmdEndRendering(commands);
    for (written) |image| vk.finishWriting(commands, image);
}

fn begin(
    commands: c.VkCommandBuffer,
    area: c.VkRect2D,
    color: ?*const c.VkRenderingAttachmentInfo,
    depth: ?*const c.VkRenderingAttachmentInfo,
) void {
    device.CmdBeginRendering(commands, &.{
        .sType = c.VK_STRUCTURE_TYPE_RENDERING_INFO,
        .renderArea = area,
        .layerCount = 1,
        .colorAttachmentCount = @intFromBool(color != null),
        .pColorAttachments = color,
        .pDepthAttachment = depth,
    });
    device.CmdSetViewport(commands, 0, 1, &.{
        .x = @floatFromInt(area.offset.x),
        .y = @floatFromInt(area.offset.y),
        .width = @floatFromInt(area.extent.width),
        .height = @floatFromInt(area.extent.height),
        .maxDepth = 1,
    });
    device.CmdSetScissor(commands, 0, 1, &area);
}
