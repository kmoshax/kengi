//! Vulkan's functions, which are found while the program runs.
const std = @import("std");
const c = @import("c");

pub var instance: Table(instance_names) = undefined;
pub var device: Table(device_names) = undefined;
pub var swapchain: Table(swapchain_names) = undefined;

pub const Finder = Function("GetInstanceProcAddr");

pub fn open() !Finder {
    const file = if (@import("builtin").os.tag == .windows) "vulkan-1.dll" else "libvulkan.so.1";
    const library = c.SDL_LoadObject(file) orelse return error.NoVulkan;
    return @ptrCast(c.SDL_LoadFunction(library, "vkGetInstanceProcAddr") orelse return error.NoVulkan);
}

/// Those about windows are missing when none was asked for, and nothing calls them then.
pub fn loadInstance(find: Finder, handle: c.VkInstance, with_window: bool) !void {
    inline for (instance_names) |name| {
        if (find(handle, "vk" ++ name)) |function| {
            @field(instance, name) = @ptrCast(function);
        } else if (with_window) return error.NoVulkan;
    }
}

pub fn loadDevice(handle: c.VkDevice, with_window: bool) !void {
    try loadFrom(handle, &device, device_names);
    if (with_window) try loadFrom(handle, &swapchain, swapchain_names);
}

fn loadFrom(handle: c.VkDevice, table: anytype, comptime names: anytype) !void {
    inline for (names) |name| {
        @field(table, name) = @ptrCast(instance.GetDeviceProcAddr(handle, "vk" ++ name) orelse return error.OldDriver);
    }
}

pub fn Function(comptime name: []const u8) type {
    return @typeInfo(@field(c, "PFN_vk" ++ name)).optional.child;
}

fn Table(comptime names: anytype) type {
    var types: [names.len]type = undefined;
    var fields: [names.len][]const u8 = undefined;
    for (names, &types, &fields) |name, *function, *field| {
        function.* = Function(name);
        field.* = name;
    }
    return @Struct(.auto, null, &fields, &types, &@splat(.{}));
}

const instance_names = .{
    "DestroyInstance",
    "EnumeratePhysicalDevices",
    "GetPhysicalDeviceProperties2",
    "GetPhysicalDeviceFeatures2",
    "GetPhysicalDeviceMemoryProperties",
    "GetPhysicalDeviceQueueFamilyProperties",
    "CreateDevice",
    "GetDeviceProcAddr",
    "DestroySurfaceKHR",
    "GetPhysicalDeviceSurfaceSupportKHR",
    "GetPhysicalDeviceSurfaceCapabilitiesKHR",
    "GetPhysicalDeviceSurfaceFormatsKHR",
    "GetPhysicalDeviceSurfacePresentModesKHR",
};

const device_names = .{
    "DestroyDevice",
    "GetDeviceQueue",
    "DeviceWaitIdle",
    "QueueSubmit2",
    "CreateCommandPool",
    "ResetCommandPool",
    "DestroyCommandPool",
    "AllocateCommandBuffers",
    "BeginCommandBuffer",
    "EndCommandBuffer",
    "CreateSemaphore",
    "DestroySemaphore",
    "WaitSemaphores",
    "GetSemaphoreCounterValue",
    "CreateBuffer",
    "DestroyBuffer",
    "GetBufferMemoryRequirements",
    "BindBufferMemory",
    "GetBufferDeviceAddress",
    "CreateImage",
    "DestroyImage",
    "GetImageMemoryRequirements",
    "BindImageMemory",
    "CreateImageView",
    "DestroyImageView",
    "AllocateMemory",
    "FreeMemory",
    "MapMemory",
    "CreateSampler",
    "DestroySampler",
    "CreateDescriptorSetLayout",
    "DestroyDescriptorSetLayout",
    "CreateDescriptorPool",
    "DestroyDescriptorPool",
    "AllocateDescriptorSets",
    "UpdateDescriptorSets",
    "CreatePipelineLayout",
    "DestroyPipelineLayout",
    "CreateShaderModule",
    "DestroyShaderModule",
    "CreateGraphicsPipelines",
    "CreateComputePipelines",
    "DestroyPipeline",
    "CreatePipelineCache",
    "GetPipelineCacheData",
    "DestroyPipelineCache",
    "CreateQueryPool",
    "DestroyQueryPool",
    "GetQueryPoolResults",
    "CmdResetQueryPool",
    "CmdWriteTimestamp2",
    "CmdPipelineBarrier2",
    "CmdBeginRendering",
    "CmdEndRendering",
    "CmdBindPipeline",
    "CmdBindDescriptorSets",
    "CmdPushConstants",
    "CmdSetViewport",
    "CmdSetScissor",
    "CmdDraw",
    "CmdDrawIndexed",
    "CmdDrawIndexedIndirect",
    "CmdDrawIndexedIndirectCount",
    "CmdFillBuffer",
    "CmdBindIndexBuffer",
    "CmdSetCullMode",
    "CmdCopyBufferToImage2",
    "CmdDispatch",
    "CmdDispatchIndirect",
    "CmdBlitImage2",
    "CmdCopyImageToBuffer2",
};

const swapchain_names = .{ "CreateSwapchainKHR", "DestroySwapchainKHR", "GetSwapchainImagesKHR", "AcquireNextImageKHR", "QueuePresentKHR" };
