const std = @import("std");
const vk = @import("vulkan.zig");
const c = vk.c;
const device = vk.device;

const max_images = 8;

/// The images that a window shows, one after the other.
pub const Window = struct {
    sdl: *c.SDL_Window,
    vsync: bool,
    chain: c.VkSwapchainKHR = null,
    images: [max_images]c.VkImage = undefined,
    /// Says that a finished picture is in the image.
    ready: [max_images]c.VkSemaphore = @splat(null),
    format: c.VkFormat = 0,
    width: u32 = 0,
    height: u32 = 0,
    /// The window changed size, or something else made its images outdated.
    old: bool = true,

    /// Makes the images again, in the size the window has now. There are none while it is hidden.
    pub fn make(self: *Window, gpu: *vk.Gpu) !void {
        gpu.waitUntilIdle();
        self.free(gpu);

        var limits: c.VkSurfaceCapabilitiesKHR = undefined;
        try vk.check(vk.instance.GetPhysicalDeviceSurfaceCapabilitiesKHR(gpu.physical, gpu.surface, &limits));
        self.measure(limits);
        if (self.width == 0 or self.height == 0) return;

        const format = chooseFormat(gpu);
        const most_images = if (limits.maxImageCount == 0) max_images else @min(max_images, limits.maxImageCount);
        self.format = format.format;
        try vk.check(vk.swapchain.CreateSwapchainKHR(gpu.device, &.{
            .sType = c.VK_STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR,
            .surface = gpu.surface,
            .minImageCount = @min(most_images, @max(3, limits.minImageCount)),
            .imageFormat = format.format,
            .imageColorSpace = format.colorSpace,
            .imageExtent = .{ .width = self.width, .height = self.height },
            .imageArrayLayers = 1,
            .imageUsage = c.VK_IMAGE_USAGE_TRANSFER_DST_BIT,
            .preTransform = limits.currentTransform,
            .compositeAlpha = c.VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR,
            .presentMode = self.chooseMode(gpu),
            .clipped = 1,
        }, null, &self.chain));

        var count: u32 = max_images;
        try vk.check(vk.swapchain.GetSwapchainImagesKHR(gpu.device, self.chain, &count, &self.images));
        for (self.ready[0..count]) |*ready| ready.* = try gpu.semaphore();
        self.old = false;
    }

    pub fn free(self: *Window, gpu: *vk.Gpu) void {
        for (&self.ready) |*ready| {
            if (ready.* != null) device.DestroySemaphore(gpu.device, ready.*, null);
            ready.* = null;
        }
        if (self.chain != null) vk.swapchain.DestroySwapchainKHR(gpu.device, self.chain, null);
        self.chain = null;
    }

    /// How many pictures a second the screen shows that the window is on, if the system knows.
    pub fn speed(self: *const Window) ?f32 {
        const mode = c.SDL_GetCurrentDisplayMode(c.SDL_GetDisplayForWindow(self.sdl)) orelse return null;
        return if (mode.*.refresh_rate > 0) mode.*.refresh_rate else null;
    }

    /// Some systems say how large the images must be, others take any size.
    fn measure(self: *Window, limits: c.VkSurfaceCapabilitiesKHR) void {
        const takes_any = limits.currentExtent.width == std.math.maxInt(u32);
        if (!takes_any) {
            self.width = limits.currentExtent.width;
            self.height = limits.currentExtent.height;
            return;
        }

        var width: c_int = 0;
        var height: c_int = 0;
        _ = c.SDL_GetWindowSizeInPixels(self.sdl, &width, &height);
        self.width = std.math.clamp(@as(u32, @intCast(width)), limits.minImageExtent.width, limits.maxImageExtent.width);
        self.height = std.math.clamp(@as(u32, @intCast(height)), limits.minImageExtent.height, limits.maxImageExtent.height);
    }

    fn chooseFormat(gpu: *const vk.Gpu) c.VkSurfaceFormatKHR {
        var formats: [64]c.VkSurfaceFormatKHR = undefined;
        var count: u32 = formats.len;
        _ = vk.instance.GetPhysicalDeviceSurfaceFormatsKHR(gpu.physical, gpu.surface, &count, &formats);
        for (formats[0..count]) |format| switch (format.format) {
            c.VK_FORMAT_B8G8R8A8_UNORM, c.VK_FORMAT_R8G8B8A8_UNORM => return format,
            else => {},
        };
        return formats[0];
    }

    /// Every system can wait for the screen. Not all can do without.
    fn chooseMode(self: *const Window, gpu: *const vk.Gpu) c.VkPresentModeKHR {
        const waits = c.VK_PRESENT_MODE_FIFO_KHR;
        const newest_only = c.VK_PRESENT_MODE_MAILBOX_KHR;
        if (self.vsync) return waits;

        var modes: [16]c.VkPresentModeKHR = undefined;
        var count: u32 = modes.len;
        _ = vk.instance.GetPhysicalDeviceSurfacePresentModesKHR(gpu.physical, gpu.surface, &count, &modes);
        return if (std.mem.findScalar(c.VkPresentModeKHR, modes[0..count], newest_only) != null) newest_only else waits;
    }

    /// Which image to draw to next, or null when they are outdated. `free_again` says when it is no longer shown.
    pub fn next(self: *Window, gpu: *vk.Gpu, free_again: c.VkSemaphore) !?u32 {
        var which: u32 = 0;
        const result = vk.swapchain.AcquireNextImageKHR(gpu.device, self.chain, std.math.maxInt(u64), free_again, null, &which);
        return if (try self.isStillGood(result)) which else null;
    }

    pub fn show(self: *Window, gpu: *vk.Gpu, which: u32) !void {
        _ = try self.isStillGood(vk.swapchain.QueuePresentKHR(gpu.queue, &.{
            .sType = c.VK_STRUCTURE_TYPE_PRESENT_INFO_KHR,
            .waitSemaphoreCount = 1,
            .pWaitSemaphores = &self.ready[which],
            .swapchainCount = 1,
            .pSwapchains = &self.chain,
            .pImageIndices = &which,
        }));
    }

    fn isStillGood(self: *Window, result: c.VkResult) !bool {
        if (result == c.VK_ERROR_OUT_OF_DATE_KHR) {
            self.old = true;
            return false;
        }
        try vk.check(result);
        return true;
    }

    /// Copies the finished picture to the window's image `which`.
    pub fn copy(self: *const Window, commands: c.VkCommandBuffer, from: vk.Image, which: u32) void {
        const to = self.images[which];
        const writing = c.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;
        vk.barrier(commands, to, self.format, c.VK_IMAGE_LAYOUT_UNDEFINED, writing);

        const area = [2]c.VkOffset3D{ .{}, .{ .x = @intCast(from.width), .y = @intCast(from.height), .z = 1 } };
        const layer = c.VkImageSubresourceLayers{ .aspectMask = c.VK_IMAGE_ASPECT_COLOR_BIT, .layerCount = 1 };
        const region = c.VkImageBlit2{
            .sType = c.VK_STRUCTURE_TYPE_IMAGE_BLIT_2,
            .srcSubresource = layer,
            .srcOffsets = area,
            .dstSubresource = layer,
            .dstOffsets = area,
        };
        device.CmdBlitImage2(commands, &.{
            .sType = c.VK_STRUCTURE_TYPE_BLIT_IMAGE_INFO_2,
            .srcImage = from.handle,
            .srcImageLayout = vk.general,
            .dstImage = to,
            .dstImageLayout = writing,
            .regionCount = 1,
            .pRegions = &region,
        });
        vk.barrier(commands, to, self.format, writing, c.VK_IMAGE_LAYOUT_PRESENT_SRC_KHR);
    }
};
