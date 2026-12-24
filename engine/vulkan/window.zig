//! The images that a window shows, one after the other.
const std = @import("std");
const vk = @import("vulkan.zig");
const c = vk.c;
const dev = &vk.dev;

pub const Window = struct {
    sdl: *c.SDL_Window,
    vsync: bool,
    chain: c.VkSwapchainKHR = null,
    images: [8]c.VkImage = undefined,
    /// Says that a finished picture is in the image.
    ready: [8]c.VkSemaphore = @splat(null),
    format: c.VkFormat = 0,
    width: u32 = 0,
    height: u32 = 0,
    /// The window changed size, or something else made its images outdated.
    old: bool = true,

    /// Makes the images again, in the size the window has now. There are none while it is hidden.
    pub fn make(self: *Window, g: *vk.Gpu) !void {
        _ = dev.DeviceWaitIdle(g.device);
        self.free(g);
        var caps: c.VkSurfaceCapabilitiesKHR = undefined;
        try vk.check(vk.in.GetPhysicalDeviceSurfaceCapabilitiesKHR(g.physical, g.surface, &caps));
        var wide: c_int = 0;
        var high: c_int = 0;
        _ = c.SDL_GetWindowSizeInPixels(self.sdl, &wide, &high);
        const any_size = caps.currentExtent.width == std.math.maxInt(u32);
        self.width = if (any_size) std.math.clamp(@as(u32, @intCast(wide)), caps.minImageExtent.width, caps.maxImageExtent.width) else caps.currentExtent.width;
        self.height = if (any_size) std.math.clamp(@as(u32, @intCast(high)), caps.minImageExtent.height, caps.maxImageExtent.height) else caps.currentExtent.height;
        if (self.width == 0 or self.height == 0) return;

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
        if (!self.vsync) for (modes[0..n]) |m| if (m == c.VK_PRESENT_MODE_MAILBOX_KHR) {
            mode = m;
        };
        self.format = format.format;
        const most = if (caps.maxImageCount == 0) 8 else @min(8, caps.maxImageCount);
        try vk.check(vk.win.CreateSwapchainKHR(g.device, &.{
            .sType = c.VK_STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR,
            .surface = g.surface,
            .minImageCount = @min(most, @max(3, caps.minImageCount)),
            .imageFormat = format.format,
            .imageColorSpace = format.colorSpace,
            .imageExtent = .{ .width = self.width, .height = self.height },
            .imageArrayLayers = 1,
            .imageUsage = c.VK_IMAGE_USAGE_TRANSFER_DST_BIT,
            .preTransform = caps.currentTransform,
            .compositeAlpha = c.VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR,
            .presentMode = mode,
            .clipped = 1,
        }, null, &self.chain));
        n = self.images.len;
        try vk.check(vk.win.GetSwapchainImagesKHR(g.device, self.chain, &n, &self.images));
        for (self.ready[0..n]) |*s| s.* = try g.semaphore();
        self.old = false;
    }

    pub fn free(self: *Window, g: *vk.Gpu) void {
        for (&self.ready) |*s| {
            if (s.* != null) dev.DestroySemaphore(g.device, s.*, null);
            s.* = null;
        }
        if (self.chain != null) vk.win.DestroySwapchainKHR(g.device, self.chain, null);
        self.chain = null;
    }

    /// Which image to draw to next, or null when they are outdated. `free_again` says when it is no longer shown.
    pub fn next(self: *Window, g: *vk.Gpu, free_again: c.VkSemaphore) !?u32 {
        var which: u32 = 0;
        vk.check(vk.win.AcquireNextImageKHR(g.device, self.chain, std.math.maxInt(u64), free_again, null, &which)) catch |e| {
            if (e != error.OutOfDate) return e;
            self.old = true;
            return null;
        };
        return which;
    }

    /// Copies the finished picture to the window's image `which`.
    pub fn copy(self: *const Window, cmd: c.VkCommandBuffer, from: vk.Image, which: u32) void {
        const to = self.images[which];
        const writing = c.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;
        vk.barrier(cmd, to, self.format, c.VK_IMAGE_LAYOUT_UNDEFINED, writing);
        const area = [2]c.VkOffset3D{ .{}, .{ .x = @intCast(from.width), .y = @intCast(from.height), .z = 1 } };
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
            .srcImage = from.handle,
            .srcImageLayout = vk.general,
            .dstImage = to,
            .dstImageLayout = writing,
            .regionCount = 1,
            .pRegions = &region,
        });
        vk.barrier(cmd, to, self.format, writing, c.VK_IMAGE_LAYOUT_PRESENT_SRC_KHR);
    }

    pub fn show(self: *Window, g: *vk.Gpu, which: u32) !void {
        vk.check(vk.win.QueuePresentKHR(g.queue, &.{
            .sType = c.VK_STRUCTURE_TYPE_PRESENT_INFO_KHR,
            .waitSemaphoreCount = 1,
            .pWaitSemaphores = &self.ready[which],
            .swapchainCount = 1,
            .pSwapchains = &self.chain,
            .pImageIndices = &which,
        })) catch |e| {
            if (e != error.OutOfDate) return e;
            self.old = true;
        };
    }
};
