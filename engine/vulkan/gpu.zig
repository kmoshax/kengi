const std = @import("std");
const vk = @import("vulkan.zig");
const functions = @import("functions.zig");
const Account = @import("account.zig").Account;
const Leftover = @import("leftovers.zig").Leftover;
const Leftovers = @import("leftovers.zig").Leftovers;
const Uploads = @import("uploads.zig").Uploads;
const CommandList = vk.CommandList;
const c = vk.c;

const vulkan_version = c.VK_API_VERSION_1_3;
/// In nanoseconds. No picture takes nearly as long, even while others use the GPU too.
const patience = 10 * std.time.ns_per_s;

pub const Gpu = struct {
    gpa: std.mem.Allocator,
    instance: c.VkInstance,
    surface: c.VkSurfaceKHR,
    physical: c.VkPhysicalDevice,
    device: c.VkDevice,
    queue: c.VkQueue,
    family: u32,
    memory: c.VkPhysicalDeviceMemoryProperties,
    name: [256]u8,
    /// Nanoseconds per timestamp step.
    clock: f32,
    /// Only these bits of a timestamp count, so on some GPUs it begins again at 0 after an hour.
    clock_bits: u64,
    /// Its own memory and plenty of speed, not a small one inside the CPU.
    strong: bool,
    /// For work outside of any picture.
    list: CommandList,

    /// Counts up to the number of each work that is done. The first one has number 1.
    progress: c.VkSemaphore = null,
    /// The number of the newest work.
    given: u64 = 0,
    leftovers: Leftovers = .{},
    uploads: Uploads,

    account: Account = .{},
    /// Who takes memory from here on.
    who: []const u8 = "core",

    /// `wanted` is part of a GPU's name, or empty for the strongest one. Without a window we only draw to images.
    pub fn init(gpa: std.mem.Allocator, window: ?*c.SDL_Window, wanted: []const u8) !Gpu {
        const instance = try startVulkan(window != null);
        var surface: c.VkSurfaceKHR = null;
        if (window) |shown| {
            if (!c.SDL_Vulkan_CreateSurface(shown, instance, null, &surface)) return error.NoSurface;
        }

        const chosen = try choose(instance, surface, wanted);
        const properties = chosen.properties;
        var self: Gpu = .{
            .gpa = gpa,
            .instance = instance,
            .surface = surface,
            .physical = chosen.physical,
            .device = try openDevice(chosen, window != null),
            .queue = null,
            .family = chosen.family,
            .memory = undefined,
            .name = properties.deviceName,
            .clock = properties.limits.timestampPeriod,
            .clock_bits = clockBitsOf(chosen.physical, chosen.family),
            .strong = properties.deviceType == c.VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU,
            .list = .{},
            .uploads = undefined,
        };
        vk.device.GetDeviceQueue(self.device, self.family, 0, &self.queue);
        vk.instance.GetPhysicalDeviceMemoryProperties(self.physical, &self.memory);
        self.list = try .init(&self);
        self.progress = try self.counter();
        self.who = "uploads";
        self.uploads = try .init(&self);
        self.who = "core";
        return self;
    }

    pub fn deinit(self: *Gpu) void {
        self.waitUntilIdle();
        self.uploads.free(self);
        self.leftovers.free(self);
        self.list.free(self);
        vk.device.DestroySemaphore(self.device, self.progress, null);
        vk.device.DestroyDevice(self.device, null);
        if (self.surface != null) vk.instance.DestroySurfaceKHR(self.instance, self.surface, null);
        vk.instance.DestroyInstance(self.instance, null);
    }

    pub fn nameOf(self: *const Gpu) []const u8 {
        return std.mem.sliceTo(&self.name, 0);
    }

    pub fn waitUntilIdle(self: *const Gpu) void {
        _ = vk.device.DeviceWaitIdle(self.device);
    }

    pub fn semaphore(self: *const Gpu) !c.VkSemaphore {
        var made: c.VkSemaphore = null;
        try vk.check(vk.device.CreateSemaphore(self.device, &.{ .sType = c.VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO }, null, &made));
        return made;
    }

    fn counter(self: *const Gpu) !c.VkSemaphore {
        const counts = c.VkSemaphoreTypeCreateInfo{
            .sType = c.VK_STRUCTURE_TYPE_SEMAPHORE_TYPE_CREATE_INFO,
            .semaphoreType = c.VK_SEMAPHORE_TYPE_TIMELINE,
        };
        var made: c.VkSemaphore = null;
        const about = c.VkSemaphoreCreateInfo{ .sType = c.VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO, .pNext = &counts };
        try vk.check(vk.device.CreateSemaphore(self.device, &about, null, &made));
        return made;
    }

    /// Whatever is freed goes here. It is destroyed when nobody reads it any more, the work that is being put together included.
    pub fn leave(self: *Gpu, what: Leftover) void {
        self.leftovers.add(self, what, self.given + 1);
    }

    /// Returns when the work with this number is done. Some drivers never say that a shader has read where nothing is, and then everything
    /// that waits for the GPU waits forever, cleaning up included.
    pub fn waitFor(self: *Gpu, work: u64) !void {
        const result = vk.device.WaitSemaphores(self.device, &.{
            .sType = c.VK_STRUCTURE_TYPE_SEMAPHORE_WAIT_INFO,
            .semaphoreCount = 1,
            .pSemaphores = &self.progress,
            .pValues = &work,
        }, patience);
        if (result == c.VK_TIMEOUT) std.process.fatal("the GPU has stopped: it did not finish its work in {d} s", .{patience / std.time.ns_per_s});
        try vk.check(result);

        var done: u64 = 0;
        try vk.check(vk.device.GetSemaphoreCounterValue(self.device, self.progress, &done));
        self.leftovers.destroyUntil(self, done);
    }

    /// Begins to put work together. The GPU must be done with what was in the list. Pictures that wait to be uploaded come first.
    pub fn begin(self: *Gpu, list: CommandList) !c.VkCommandBuffer {
        const commands = try list.begin(self);
        self.uploads.record(commands);
        return commands;
    }

    /// Commands that run on their own, once the GPU has nothing else to do. `runAlone` runs them.
    pub fn beginAlone(self: *Gpu) !c.VkCommandBuffer {
        self.waitUntilIdle();
        return self.begin(self.list);
    }

    /// Returns when the GPU is done.
    pub fn runAlone(self: *Gpu) !void {
        try self.list.end();
        try self.waitFor(try self.submit(self.list.commands, .{}));
    }

    pub fn uploadNow(self: *Gpu) !void {
        _ = try self.beginAlone();
        try self.runAlone();
    }

    pub const Order = struct {
        /// It starts after this.
        after: c.VkSemaphore = null,
        /// And tells this one when it is done.
        before: c.VkSemaphore = null,
    };

    /// Gives the number of this work, for `waitFor`.
    pub fn submit(self: *Gpu, commands: c.VkCommandBuffer, order: Order) !u64 {
        const number = self.given + 1;
        const work = c.VkCommandBufferSubmitInfo{
            .sType = c.VK_STRUCTURE_TYPE_COMMAND_BUFFER_SUBMIT_INFO,
            .commandBuffer = commands,
        };
        const after = semaphoreInfo(order.after, 0);
        const told = [_]c.VkSemaphoreSubmitInfo{ semaphoreInfo(self.progress, number), semaphoreInfo(order.before, 0) };
        try vk.check(vk.device.QueueSubmit2(self.queue, 1, &.{
            .sType = c.VK_STRUCTURE_TYPE_SUBMIT_INFO_2,
            .waitSemaphoreInfoCount = @intFromBool(order.after != null),
            .pWaitSemaphoreInfos = &after,
            .commandBufferInfoCount = 1,
            .pCommandBufferInfos = &work,
            .signalSemaphoreInfoCount = if (order.before == null) 1 else 2,
            .pSignalSemaphoreInfos = &told,
        }, null));
        self.given = number;
        try self.uploads.wereGiven(self, number);
        return number;
    }
};

/// Only semaphores that count have a `value`.
fn semaphoreInfo(semaphore: c.VkSemaphore, value: u64) c.VkSemaphoreSubmitInfo {
    return .{
        .sType = c.VK_STRUCTURE_TYPE_SEMAPHORE_SUBMIT_INFO,
        .semaphore = semaphore,
        .value = value,
        .stageMask = c.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT,
    };
}

fn startVulkan(with_window: bool) !c.VkInstance {
    const find = try functions.open();
    const create: functions.Function("CreateInstance") = @ptrCast(find(null, "vkCreateInstance") orelse return error.NoVulkan);

    var extension_count: u32 = 0;
    const extensions = if (with_window) c.SDL_Vulkan_GetInstanceExtensions(&extension_count) else null;
    const program = c.VkApplicationInfo{
        .sType = c.VK_STRUCTURE_TYPE_APPLICATION_INFO,
        .pEngineName = "kengi",
        .apiVersion = vulkan_version,
    };

    var instance: c.VkInstance = null;
    try vk.check(create(&.{
        .sType = c.VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO,
        .pApplicationInfo = &program,
        .enabledExtensionCount = extension_count,
        .ppEnabledExtensionNames = @ptrCast(extensions),
    }, null, &instance));
    try functions.loadInstance(find, instance, with_window);
    return instance;
}

const Choice = struct {
    physical: c.VkPhysicalDevice,
    properties: c.VkPhysicalDeviceProperties,
    family: u32,
};

fn choose(instance: c.VkInstance, surface: c.VkSurfaceKHR, wanted: []const u8) !Choice {
    var list: [16]c.VkPhysicalDevice = undefined;
    var count: u32 = list.len;
    try vk.check(vk.instance.EnumeratePhysicalDevices(instance, &count, &list));

    var best: ?Choice = null;
    for (list[0..count]) |physical| {
        var about = c.VkPhysicalDeviceProperties2{ .sType = c.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2 };
        vk.instance.GetPhysicalDeviceProperties2(physical, &about);
        const properties = about.properties;

        const name = std.mem.sliceTo(&properties.deviceName, 0);
        const is_wanted = wanted.len == 0 or std.ascii.findIgnoreCase(name, wanted) != null;
        if (!is_wanted or properties.apiVersion < vulkan_version) continue;

        const family = familyOf(physical, surface) orelse continue;
        const is_better = if (best) |known| strength(properties) > strength(known.properties) else true;
        if (is_better) best = .{ .physical = physical, .properties = properties, .family = family };
    }
    return best orelse error.NoSuitableGpu;
}

fn strength(properties: c.VkPhysicalDeviceProperties) u32 {
    return switch (properties.deviceType) {
        c.VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU => 3,
        c.VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU => 2,
        else => 1,
    };
}

/// The queues that can draw, compute, and show pictures on the surface if there is one.
fn familyOf(physical: c.VkPhysicalDevice, surface: c.VkSurfaceKHR) ?u32 {
    var families: [32]c.VkQueueFamilyProperties = undefined;
    var count: u32 = families.len;
    vk.instance.GetPhysicalDeviceQueueFamilyProperties(physical, &count, &families);

    const needed = c.VK_QUEUE_GRAPHICS_BIT | c.VK_QUEUE_COMPUTE_BIT;
    for (families[0..count], 0..) |family, number| {
        if (family.queueFlags & needed != needed) continue;
        var can_show: c.VkBool32 = 1;
        if (surface != null) _ = vk.instance.GetPhysicalDeviceSurfaceSupportKHR(physical, @intCast(number), surface, &can_show);
        if (can_show != 0) return @intCast(number);
    }
    return null;
}

fn clockBitsOf(physical: c.VkPhysicalDevice, family: u32) u64 {
    var families: [32]c.VkQueueFamilyProperties = undefined;
    var count: u32 = families.len;
    vk.instance.GetPhysicalDeviceQueueFamilyProperties(physical, &count, &families);

    const unused = 64 - families[family].timestampValidBits;
    return if (unused == 64) 0 else @as(u64, std.math.maxInt(u64)) >> @intCast(unused);
}

fn openDevice(chosen: Choice, with_window: bool) !c.VkDevice {
    var version_1_3 = c.VkPhysicalDeviceVulkan13Features{
        .sType = c.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_3_FEATURES,
        .synchronization2 = 1,
        .dynamicRendering = 1,
    };
    var version_1_2 = c.VkPhysicalDeviceVulkan12Features{
        .sType = c.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES,
        .pNext = &version_1_3,
        .drawIndirectCount = 1,
        .bufferDeviceAddress = 1,
        .scalarBlockLayout = 1,
        .hostQueryReset = 1,
        .timelineSemaphore = 1,
        .descriptorIndexing = 1,
        .runtimeDescriptorArray = 1,
        .descriptorBindingPartiallyBound = 1,
        .shaderSampledImageArrayNonUniformIndexing = 1,
    };
    var version_1_1 = c.VkPhysicalDeviceVulkan11Features{
        .sType = c.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_1_FEATURES,
        .pNext = &version_1_2,
        .shaderDrawParameters = 1,
    };
    const features = c.VkPhysicalDeviceFeatures2{
        .sType = c.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2,
        .pNext = &version_1_1,
        .features = .{
            .shaderInt64 = 1,
            .shaderStorageImageWriteWithoutFormat = 1,
            .depthClamp = 1,
            .multiDrawIndirect = 1,
            .drawIndirectFirstInstance = 1,
            .samplerAnisotropy = 1,
            .independentBlend = 1,
            .textureCompressionBC = 1,
        },
    };

    const priority: f32 = 1;
    const queue = c.VkDeviceQueueCreateInfo{
        .sType = c.VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO,
        .queueFamilyIndex = chosen.family,
        .queueCount = 1,
        .pQueuePriorities = &priority,
    };
    const window_extensions = [_][*c]const u8{"VK_KHR_swapchain"};
    var device: c.VkDevice = null;
    try vk.check(vk.instance.CreateDevice(chosen.physical, &.{
        .sType = c.VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO,
        .pNext = &features,
        .queueCreateInfoCount = 1,
        .pQueueCreateInfos = &queue,
        .enabledExtensionCount = if (with_window) window_extensions.len else 0,
        .ppEnabledExtensionNames = &window_extensions,
    }, null, &device));
    try functions.loadDevice(device, with_window);
    return device;
}
