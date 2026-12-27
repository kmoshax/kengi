//! A thin layer over Vulkan: finds the GPU, and makes what lives in its memory. It covers what the engine uses and nothing else.
const std = @import("std");
pub const c = @import("c");

const functions = @import("functions.zig");
pub const instance = &functions.instance;
pub const device = &functions.device;
pub const swapchain = &functions.swapchain;

pub const Gpu = @import("gpu.zig").Gpu;
pub const Window = @import("window.zig").Window;
pub const Leftover = @import("leftovers.zig").Leftover;
pub const CommandList = @import("commands.zig").CommandList;
pub const Buffer = @import("memory.zig").Buffer;
pub const Image = @import("memory.zig").Image;
pub const max_levels = @import("uploads.zig").max_levels;

pub const barrier = @import("commands.zig").barrier;
pub const computeBeside = @import("commands.zig").computeBeside;
pub const finishWritingBuffers = @import("commands.zig").finishWritingBuffers;
pub const clear = @import("commands.zig").clear;
pub const compute = @import("commands.zig").compute;
pub const computeCounted = @import("commands.zig").computeCounted;
pub const discard = @import("commands.zig").discard;
pub const fill = @import("commands.zig").fill;
pub const finishWriting = @import("commands.zig").finishWriting;
pub const use = @import("commands.zig").use;

/// Every image stays in this layout, which costs next to nothing on GPUs of today.
pub const general = c.VK_IMAGE_LAYOUT_GENERAL;

pub fn check(result: c.VkResult) !void {
    if (result == c.VK_SUCCESS or result == c.VK_SUBOPTIMAL_KHR) return;
    std.log.err("Vulkan error {d}", .{result});
    return switch (result) {
        c.VK_ERROR_OUT_OF_DATE_KHR => error.OutOfDate,
        c.VK_ERROR_DEVICE_LOST => error.GpuLost,
        c.VK_ERROR_OUT_OF_DEVICE_MEMORY, c.VK_ERROR_OUT_OF_HOST_MEMORY => error.OutOfMemory,
        else => error.Vulkan,
    };
}
