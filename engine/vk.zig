//! A thin layer over Vulkan: finds the GPU, loads functions, and makes buffers, images and pipelines.
const std = @import("std");
pub const c = @import("c");

fn Fn(comptime name: []const u8) type {
    return @typeInfo(@field(c, "PFN_vk" ++ name)).optional.child;
}
const instance_names = .{
    "DestroyInstance",
    "EnumeratePhysicalDevices",
    "GetPhysicalDeviceProperties2",
    "GetPhysicalDeviceFeatures2",
    "GetPhysicalDeviceMemoryProperties",
    "GetPhysicalDeviceQueueFamilyProperties",
    "EnumerateDeviceExtensionProperties",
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
    "CreateFence",
    "DestroyFence",
    "WaitForFences",
    "ResetFences",
    "CreateSemaphore",
    "DestroySemaphore",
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
    "CmdBindIndexBuffer",
    "CmdSetCullMode",
    "CmdCopyBufferToImage2",
    "CmdDispatch",
    "CmdBlitImage2",
    "CmdCopyImageToBuffer2",
};
const window_names = .{ "CreateSwapchainKHR", "DestroySwapchainKHR", "GetSwapchainImagesKHR", "AcquireNextImageKHR", "QueuePresentKHR" };

fn Table(comptime names: anytype) type {
    var types: [names.len]type = undefined;
    var fields: [names.len][]const u8 = undefined;
    for (names, 0..) |n, i| {
        types[i] = Fn(n);
        fields[i] = n;
    }
    return @Struct(.auto, null, &fields, &types, &@splat(.{}));
}
pub var in: Table(instance_names) = undefined;
pub var dev: Table(device_names) = undefined;
pub var win: Table(window_names) = undefined;

pub fn check(r: c.VkResult) !void {
    if (r == c.VK_SUCCESS or r == c.VK_SUBOPTIMAL_KHR) return;
    std.log.err("Vulkan error {d}", .{r});
    return switch (r) {
        c.VK_ERROR_OUT_OF_DATE_KHR => error.OutOfDate,
        c.VK_ERROR_DEVICE_LOST => error.GpuLost,
        c.VK_ERROR_OUT_OF_DEVICE_MEMORY, c.VK_ERROR_OUT_OF_HOST_MEMORY => error.OutOfMemory,
        else => error.Vulkan,
    };
}

pub const Buffer = struct { handle: c.VkBuffer, memory: c.VkDeviceMemory, address: u64, bytes: []u8 };
pub const Image = struct { handle: c.VkImage, memory: c.VkDeviceMemory, view: c.VkImageView, width: u32, height: u32, format: c.VkFormat };

pub const Gpu = struct {
    instance: c.VkInstance,
    surface: c.VkSurfaceKHR = null,
    physical: c.VkPhysicalDevice,
    device: c.VkDevice,
    queue: c.VkQueue,
    family: u32,
    memory: c.VkPhysicalDeviceMemoryProperties,
    name: [256]u8,
    /// Nanoseconds per timestamp step.
    clock: f32,
    ray_queries: bool,
    /// Its own memory and plenty of speed, not a small one inside the CPU.
    strong: bool,

    /// `wanted` is part of a GPU's name, or empty for the strongest one. Without a window we only draw to images.
    pub fn init(window: ?*c.SDL_Window, wanted: []const u8) !Gpu {
        const library = c.SDL_LoadObject(if (@import("builtin").os.tag == .windows) "vulkan-1.dll" else "libvulkan.so.1") orelse return error.NoVulkan;
        const getInstance: Fn("GetInstanceProcAddr") = @ptrCast(c.SDL_LoadFunction(library, "vkGetInstanceProcAddr") orelse return error.NoVulkan);
        const create: Fn("CreateInstance") = @ptrCast(getInstance(null, "vkCreateInstance") orelse return error.NoVulkan);

        var extension_count: u32 = 0;
        const extensions = if (window != null) c.SDL_Vulkan_GetInstanceExtensions(&extension_count) else null;
        const app = c.VkApplicationInfo{ .sType = c.VK_STRUCTURE_TYPE_APPLICATION_INFO, .pEngineName = "kengi", .apiVersion = c.VK_API_VERSION_1_3 };
        var instance: c.VkInstance = null;
        try check(create(&.{
            .sType = c.VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO,
            .pApplicationInfo = &app,
            .enabledExtensionCount = extension_count,
            .ppEnabledExtensionNames = @ptrCast(extensions),
        }, null, &instance));
        inline for (instance_names) |n| {
            if (getInstance(instance, "vk" ++ n)) |f| @field(in, n) = @ptrCast(f) else if (window != null) return error.NoVulkan;
        }

        var g: Gpu = undefined;
        g.instance = instance;
        g.surface = null;
        if (window) |w| if (!c.SDL_Vulkan_CreateSurface(w, instance, null, &g.surface)) return error.NoSurface;
        try g.choose(wanted);
        try g.open(window != null);
        return g;
    }

    fn choose(g: *Gpu, wanted: []const u8) !void {
        var list: [16]c.VkPhysicalDevice = undefined;
        var n: u32 = list.len;
        try check(in.EnumeratePhysicalDevices(g.instance, &n, &list));
        var best: i32 = -1;
        for (list[0..n]) |p| {
            var props = c.VkPhysicalDeviceProperties2{ .sType = c.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2 };
            in.GetPhysicalDeviceProperties2(p, &props);
            const name = std.mem.sliceTo(&props.properties.deviceName, 0);
            var score: i32 = switch (props.properties.deviceType) {
                c.VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU => 3,
                c.VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU => 2,
                else => 1,
            };
            if (props.properties.apiVersion < c.VK_API_VERSION_1_3) continue;
            if (wanted.len > 0) score = if (std.ascii.findIgnoreCase(name, wanted) != null) 10 else continue;
            const family = g.familyOf(p) orelse continue;
            if (score <= best) continue;
            best = score;
            g.physical = p;
            g.family = family;
            g.strong = props.properties.deviceType == c.VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU;
            g.clock = props.properties.limits.timestampPeriod;
            g.name = @splat(0);
            @memcpy(g.name[0..name.len], name);
        }
        if (best < 0) return error.NoSuitableGpu;
    }
    fn familyOf(g: *Gpu, p: c.VkPhysicalDevice) ?u32 {
        var list: [32]c.VkQueueFamilyProperties = undefined;
        var n: u32 = list.len;
        in.GetPhysicalDeviceQueueFamilyProperties(p, &n, &list);
        const need = c.VK_QUEUE_GRAPHICS_BIT | c.VK_QUEUE_COMPUTE_BIT;
        for (list[0..n], 0..) |f, i| {
            if (f.queueFlags & need != need) continue;
            var can_show: c.VkBool32 = 1;
            if (g.surface != null) _ = in.GetPhysicalDeviceSurfaceSupportKHR(p, @intCast(i), g.surface, &can_show);
            if (can_show != 0) return @intCast(i);
        }
        return null;
    }

    fn open(g: *Gpu, windowed: bool) !void {
        var found: [512]c.VkExtensionProperties = undefined;
        var n: u32 = found.len;
        _ = in.EnumerateDeviceExtensionProperties(g.physical, null, &n, &found);
        const Has = struct {
            fn has(list: []c.VkExtensionProperties, name: []const u8) bool {
                for (list) |*e| if (std.mem.eql(u8, std.mem.sliceTo(&e.extensionName, 0), name)) return true;
                return false;
            }
        };
        g.ray_queries = Has.has(found[0..n], "VK_KHR_ray_query") and Has.has(found[0..n], "VK_KHR_acceleration_structure");

        var v13 = c.VkPhysicalDeviceVulkan13Features{
            .sType = c.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_3_FEATURES,
            .synchronization2 = 1,
            .dynamicRendering = 1,
        };
        var v12 = c.VkPhysicalDeviceVulkan12Features{
            .sType = c.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES,
            .pNext = &v13,
            .bufferDeviceAddress = 1,
            .scalarBlockLayout = 1,
            .hostQueryReset = 1,
            .descriptorIndexing = 1,
            .runtimeDescriptorArray = 1,
            .descriptorBindingPartiallyBound = 1,
            .shaderSampledImageArrayNonUniformIndexing = 1,
        };
        var v11 = c.VkPhysicalDeviceVulkan11Features{
            .sType = c.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_1_FEATURES,
            .pNext = &v12,
            .shaderDrawParameters = 1,
        };
        const features = c.VkPhysicalDeviceFeatures2{
            .sType = c.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2,
            .pNext = &v11,
            .features = .{
                .shaderInt64 = 1,
                .shaderStorageImageWriteWithoutFormat = 1,
                .depthClamp = 1,
                .samplerAnisotropy = 1,
                .textureCompressionBC = 1,
            },
        };

        const names = [_][*c]const u8{"VK_KHR_swapchain"};
        const priority: f32 = 1;
        const queue = c.VkDeviceQueueCreateInfo{
            .sType = c.VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO,
            .queueFamilyIndex = g.family,
            .queueCount = 1,
            .pQueuePriorities = &priority,
        };
        try check(in.CreateDevice(g.physical, &.{
            .sType = c.VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO,
            .pNext = &features,
            .queueCreateInfoCount = 1,
            .pQueueCreateInfos = &queue,
            .enabledExtensionCount = if (windowed) 1 else 0,
            .ppEnabledExtensionNames = &names,
        }, null, &g.device));
        inline for (device_names) |f| @field(dev, f) = @ptrCast(in.GetDeviceProcAddr(g.device, "vk" ++ f) orelse return error.OldDriver);
        if (windowed) inline for (window_names) |f| {
            @field(win, f) = @ptrCast(in.GetDeviceProcAddr(g.device, "vk" ++ f) orelse return error.OldDriver);
        };
        dev.GetDeviceQueue(g.device, g.family, 0, &g.queue);
        in.GetPhysicalDeviceMemoryProperties(g.physical, &g.memory);
    }

    pub fn deinit(g: *Gpu) void {
        _ = dev.DeviceWaitIdle(g.device);
        dev.DestroyDevice(g.device, null);
        if (g.surface != null) in.DestroySurfaceKHR(g.instance, g.surface, null);
        in.DestroyInstance(g.instance, null);
    }

    fn allocate(g: *Gpu, need: c.VkMemoryRequirements, wishes: []const u32) !c.VkDeviceMemory {
        for (wishes) |wish| for (g.memory.memoryTypes[0..g.memory.memoryTypeCount], 0..) |t, i| {
            if (need.memoryTypeBits >> @intCast(i) & 1 == 0 or t.propertyFlags & wish != wish) continue;
            const flags = c.VkMemoryAllocateFlagsInfo{
                .sType = c.VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_FLAGS_INFO,
                .flags = c.VK_MEMORY_ALLOCATE_DEVICE_ADDRESS_BIT,
            };
            var m: c.VkDeviceMemory = null;
            if (dev.AllocateMemory(g.device, &.{
                .sType = c.VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO,
                .pNext = &flags,
                .allocationSize = need.size,
                .memoryTypeIndex = @intCast(i),
            }, null, &m) == c.VK_SUCCESS) return m;
        };
        return error.OutOfMemory;
    }

    /// Memory the CPU writes and the GPU reads, or the other way round when `reading`.
    pub fn buffer(g: *Gpu, size: usize, reading: bool) !Buffer {
        var b: Buffer = undefined;
        const usage = c.VK_BUFFER_USAGE_STORAGE_BUFFER_BIT | c.VK_BUFFER_USAGE_INDEX_BUFFER_BIT | c.VK_BUFFER_USAGE_SHADER_DEVICE_ADDRESS_BIT | c.VK_BUFFER_USAGE_TRANSFER_DST_BIT | c.VK_BUFFER_USAGE_TRANSFER_SRC_BIT;
        try check(dev.CreateBuffer(g.device, &.{ .sType = c.VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, .size = size, .usage = usage }, null, &b.handle));
        var need: c.VkMemoryRequirements = undefined;
        dev.GetBufferMemoryRequirements(g.device, b.handle, &need);
        const shared = c.VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | c.VK_MEMORY_PROPERTY_HOST_COHERENT_BIT;
        b.memory = try g.allocate(need, if (reading) &.{ shared | c.VK_MEMORY_PROPERTY_HOST_CACHED_BIT, shared } else &.{ shared | c.VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT, shared });
        try check(dev.BindBufferMemory(g.device, b.handle, b.memory, 0));
        var p: ?*anyopaque = null;
        try check(dev.MapMemory(g.device, b.memory, 0, size, 0, &p));
        b.bytes = @as([*]u8, @ptrCast(p.?))[0..size];
        b.address = dev.GetBufferDeviceAddress(g.device, &.{ .sType = c.VK_STRUCTURE_TYPE_BUFFER_DEVICE_ADDRESS_INFO, .buffer = b.handle });
        return b;
    }
    pub fn freeBuffer(g: *Gpu, b: Buffer) void {
        dev.DestroyBuffer(g.device, b.handle, null);
        dev.FreeMemory(g.device, b.memory, null);
    }

    pub fn image(g: *Gpu, width: u32, height: u32, format: c.VkFormat, usage: u32, samples: u32) !Image {
        return g.imageWith(width, height, format, usage, samples, 1);
    }
    pub fn imageWith(g: *Gpu, width: u32, height: u32, format: c.VkFormat, usage: u32, samples: u32, levels: u32) !Image {
        var i: Image = .{ .handle = null, .memory = null, .view = null, .width = width, .height = height, .format = format };
        try check(dev.CreateImage(g.device, &.{
            .sType = c.VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO,
            .imageType = c.VK_IMAGE_TYPE_2D,
            .format = format,
            .extent = .{ .width = width, .height = height, .depth = 1 },
            .mipLevels = levels,
            .arrayLayers = 1,
            .samples = samples,
            .tiling = c.VK_IMAGE_TILING_OPTIMAL,
            .usage = usage,
        }, null, &i.handle));
        var need: c.VkMemoryRequirements = undefined;
        dev.GetImageMemoryRequirements(g.device, i.handle, &need);
        i.memory = try g.allocate(need, &.{c.VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT});
        try check(dev.BindImageMemory(g.device, i.handle, i.memory, 0));
        try check(dev.CreateImageView(g.device, &.{
            .sType = c.VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO,
            .image = i.handle,
            .viewType = c.VK_IMAGE_VIEW_TYPE_2D,
            .format = format,
            .subresourceRange = whole(format),
        }, null, &i.view));
        return i;
    }
    pub fn freeImage(g: *Gpu, i: Image) void {
        dev.DestroyImageView(g.device, i.view, null);
        dev.DestroyImage(g.device, i.handle, null);
        dev.FreeMemory(g.device, i.memory, null);
    }
};

pub fn whole(format: c.VkFormat) c.VkImageSubresourceRange {
    return .{
        .aspectMask = if (format == c.VK_FORMAT_D32_SFLOAT) c.VK_IMAGE_ASPECT_DEPTH_BIT else c.VK_IMAGE_ASPECT_COLOR_BIT,
        .levelCount = c.VK_REMAINING_MIP_LEVELS,
        .layerCount = 1,
    };
}

/// Everything written before is finished and visible, and the image has the new layout. This waits for more than
/// strictly needed, which costs little with a handful of passes and rules out a whole class of mistakes.
pub fn barrier(cmd: c.VkCommandBuffer, handle: c.VkImage, format: c.VkFormat, from: c.VkImageLayout, to: c.VkImageLayout) void {
    const b = c.VkImageMemoryBarrier2{
        .sType = c.VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER_2,
        .srcStageMask = c.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT,
        .srcAccessMask = c.VK_ACCESS_2_MEMORY_WRITE_BIT,
        .dstStageMask = c.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT,
        .dstAccessMask = c.VK_ACCESS_2_MEMORY_READ_BIT | c.VK_ACCESS_2_MEMORY_WRITE_BIT,
        .oldLayout = from,
        .newLayout = to,
        .srcQueueFamilyIndex = c.VK_QUEUE_FAMILY_IGNORED,
        .dstQueueFamilyIndex = c.VK_QUEUE_FAMILY_IGNORED,
        .image = handle,
        .subresourceRange = whole(format),
    };
    dev.CmdPipelineBarrier2(cmd, &.{ .sType = c.VK_STRUCTURE_TYPE_DEPENDENCY_INFO, .imageMemoryBarrierCount = 1, .pImageMemoryBarriers = &b });
}

/// Everything written to buffers before is finished and visible to whatever comes next.
pub fn sync(cmd: c.VkCommandBuffer) void {
    const b = c.VkMemoryBarrier2{
        .sType = c.VK_STRUCTURE_TYPE_MEMORY_BARRIER_2,
        .srcStageMask = c.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT,
        .srcAccessMask = c.VK_ACCESS_2_MEMORY_WRITE_BIT,
        .dstStageMask = c.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT,
        .dstAccessMask = c.VK_ACCESS_2_MEMORY_READ_BIT | c.VK_ACCESS_2_MEMORY_WRITE_BIT,
    };
    dev.CmdPipelineBarrier2(cmd, &.{ .sType = c.VK_STRUCTURE_TYPE_DEPENDENCY_INFO, .memoryBarrierCount = 1, .pMemoryBarriers = &b });
}
