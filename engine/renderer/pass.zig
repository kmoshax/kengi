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
    var depth = attached(shadow, c.VK_ATTACHMENT_LOAD_OP_CLEAR, c.VK_ATTACHMENT_STORE_OP_STORE);
    depth.clearValue = .{ .depthStencil = .{ .depth = nothing_in_shadow } };
    begin(commands, area, &.{}, &depth);
}

pub const Over = enum { nothing, picture };

/// What solid things tell about themselves. Only a part of the images is used, `size` from their corner. Where nothing is drawn, only the
/// depth can be read.
pub fn beginSolid(commands: c.VkCommandBuffer, targets: *const Targets, size: [2]u32, over: Over) void {
    const is_first = over == .nothing;
    var told: [targets.solid.len]c.VkRenderingAttachmentInfo = undefined;
    for (&told, targets.solid) |*one, image| one.* = attached(image, if (is_first) c.VK_ATTACHMENT_LOAD_OP_DONT_CARE else c.VK_ATTACHMENT_LOAD_OP_LOAD, c.VK_ATTACHMENT_STORE_OP_STORE);
    var depth = attached(targets.depth, if (is_first) c.VK_ATTACHMENT_LOAD_OP_CLEAR else c.VK_ATTACHMENT_LOAD_OP_LOAD, c.VK_ATTACHMENT_STORE_OP_STORE);
    depth.clearValue = .{ .depthStencil = .{ .depth = nothing_in_view } };
    begin(commands, .{ .extent = .{ .width = size[0], .height = size[1] } }, &told, &depth);
}

/// What lets the light behind it shine through. It can read how far away everything solid is.
pub fn beginClear(commands: c.VkCommandBuffer, targets: *const Targets, size: [2]u32) void {
    const colors = [_]c.VkRenderingAttachmentInfo{
        attached(targets.hdr(), c.VK_ATTACHMENT_LOAD_OP_LOAD, c.VK_ATTACHMENT_STORE_OP_STORE),
        attached(targets.moved(), c.VK_ATTACHMENT_LOAD_OP_LOAD, c.VK_ATTACHMENT_STORE_OP_STORE),
    };
    const depth = attached(targets.depth, c.VK_ATTACHMENT_LOAD_OP_LOAD, c.VK_ATTACHMENT_STORE_OP_NONE);
    begin(commands, .{ .extent = .{ .width = size[0], .height = size[1] } }, &colors, &depth);
}

/// What passes by before all of that, over nothing.
pub fn beginFalling(commands: c.VkCommandBuffer, falling: vk.Image, depth_image: vk.Image, size: [2]u32) void {
    const color = attached(falling, c.VK_ATTACHMENT_LOAD_OP_CLEAR, c.VK_ATTACHMENT_STORE_OP_STORE);
    const depth = attached(depth_image, c.VK_ATTACHMENT_LOAD_OP_LOAD, c.VK_ATTACHMENT_STORE_OP_NONE);
    begin(commands, .{ .extent = .{ .width = size[0], .height = size[1] } }, &.{color}, &depth);
}

fn attached(image: vk.Image, begins: c.VkAttachmentLoadOp, ends: c.VkAttachmentStoreOp) c.VkRenderingAttachmentInfo {
    return .{
        .sType = c.VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO,
        .imageView = image.view,
        .imageLayout = vk.general,
        .loadOp = begins,
        .storeOp = ends,
    };
}

/// All of the finished picture.
pub fn beginFlats(commands: c.VkCommandBuffer, screen: vk.Image, over: Over) void {
    const color = c.VkRenderingAttachmentInfo{
        .sType = c.VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO,
        .imageView = screen.drawn_view,
        .imageLayout = vk.general,
        .loadOp = if (over == .nothing) c.VK_ATTACHMENT_LOAD_OP_CLEAR else c.VK_ATTACHMENT_LOAD_OP_LOAD,
        .storeOp = c.VK_ATTACHMENT_STORE_OP_STORE,
        .clearValue = .{ .color = .{ .float32 = .{ 0, 0, 0, 1 } } },
    };
    begin(commands, .{ .extent = .{ .width = screen.width, .height = screen.height } }, &.{color}, null);
}

/// What was drawn can be read from now on.
pub fn end(commands: c.VkCommandBuffer, written: []const vk.Image) void {
    device.CmdEndRendering(commands);
    for (written) |image| vk.finishWriting(commands, image);
}

fn begin(
    commands: c.VkCommandBuffer,
    area: c.VkRect2D,
    colors: []const c.VkRenderingAttachmentInfo,
    depth: ?*const c.VkRenderingAttachmentInfo,
) void {
    device.CmdBeginRendering(commands, &.{
        .sType = c.VK_STRUCTURE_TYPE_RENDERING_INFO,
        .renderArea = area,
        .layerCount = 1,
        .colorAttachmentCount = @intCast(colors.len),
        .pColorAttachments = colors.ptr,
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
