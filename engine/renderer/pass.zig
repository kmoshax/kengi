//! Where the things that are drawn next end up: in the shadow map, or in the picture.
const vk = @import("vulkan");
const Targets = @import("targets.zig").Targets;
const c = vk.c;
const device = vk.device;

/// Depth of nothing. In the picture it is 1 near the eye and 0 far away, in the shadow map the other way round.
const nothing_in_shadow = 1;
const nothing_in_view = 0;

pub fn beginShadows(commands: c.VkCommandBuffer, shadow: vk.Image) void {
    const depth = c.VkRenderingAttachmentInfo{
        .sType = c.VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO,
        .imageView = shadow.view,
        .imageLayout = vk.general,
        .loadOp = c.VK_ATTACHMENT_LOAD_OP_CLEAR,
        .storeOp = c.VK_ATTACHMENT_STORE_OP_STORE,
        .clearValue = .{ .depthStencil = .{ .depth = nothing_in_shadow } },
    };
    begin(commands, .{ shadow.width, shadow.height }, null, &depth);
}

/// The several samples of a pixel become one at the end. Only a part of the images is used, `size` from their corner.
pub fn beginWorld(commands: c.VkCommandBuffer, targets: *const Targets, size: [2]u32) void {
    const color = c.VkRenderingAttachmentInfo{
        .sType = c.VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO,
        .imageView = targets.color.view,
        .imageLayout = vk.general,
        .resolveMode = c.VK_RESOLVE_MODE_AVERAGE_BIT,
        .resolveImageView = targets.hdr.view,
        .resolveImageLayout = vk.general,
        .loadOp = c.VK_ATTACHMENT_LOAD_OP_DONT_CARE,
        .storeOp = c.VK_ATTACHMENT_STORE_OP_DONT_CARE,
    };
    const depth = c.VkRenderingAttachmentInfo{
        .sType = c.VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO,
        .imageView = targets.depth.view,
        .imageLayout = vk.general,
        .resolveMode = c.VK_RESOLVE_MODE_SAMPLE_ZERO_BIT,
        .resolveImageView = targets.far.view,
        .resolveImageLayout = vk.general,
        .loadOp = c.VK_ATTACHMENT_LOAD_OP_CLEAR,
        .storeOp = c.VK_ATTACHMENT_STORE_OP_DONT_CARE,
        .clearValue = .{ .depthStencil = .{ .depth = nothing_in_view } },
    };
    begin(commands, size, &color, &depth);
}

/// What was drawn can be read from now on.
pub fn end(commands: c.VkCommandBuffer, written: []const vk.Image) void {
    device.CmdEndRendering(commands);
    for (written) |image| vk.finishWriting(commands, image);
}

fn begin(
    commands: c.VkCommandBuffer,
    size: [2]u32,
    color: ?*const c.VkRenderingAttachmentInfo,
    depth: *const c.VkRenderingAttachmentInfo,
) void {
    const width, const height = size;
    const area = c.VkRect2D{ .extent = .{ .width = width, .height = height } };
    device.CmdBeginRendering(commands, &.{
        .sType = c.VK_STRUCTURE_TYPE_RENDERING_INFO,
        .renderArea = area,
        .layerCount = 1,
        .colorAttachmentCount = @intFromBool(color != null),
        .pColorAttachments = color,
        .pDepthAttachment = depth,
    });
    device.CmdSetViewport(commands, 0, 1, &.{ .width = @floatFromInt(width), .height = @floatFromInt(height), .maxDepth = 1 });
    device.CmdSetScissor(commands, 0, 1, &area);
}
