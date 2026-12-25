const std = @import("std");
const At = @import("shaders").At;
const vk = @import("vulkan.zig");
const Gpu = vk.Gpu;
const c = vk.c;
const device = vk.device;

/// A list that the CPU and the GPU both see.
pub fn Buffer(comptime T: type) type {
    return struct {
        const Self = @This();
        handle: c.VkBuffer = null,
        memory: Memory = .{},
        address: At(T) = .nowhere,
        items: []T = &.{},

        /// Who reads it decides where it lies.
        pub fn init(gpu: *Gpu, count: usize, reader: enum { gpu, cpu }) !Self {
            const size = count * @sizeOf(T);
            var self: Self = .{};
            errdefer self.free(gpu);

            try vk.check(device.CreateBuffer(gpu.device, &.{
                .sType = c.VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO,
                .size = size,
                .usage = any_use,
            }, null, &self.handle));

            var needs: c.VkMemoryRequirements = undefined;
            device.GetBufferMemoryRequirements(gpu.device, self.handle, &needs);
            const seen_by_both: u32 = c.VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | c.VK_MEMORY_PROPERTY_HOST_COHERENT_BIT;
            const wanted: u32 = switch (reader) {
                .gpu => on_the_card,
                .cpu => c.VK_MEMORY_PROPERTY_HOST_CACHED_BIT,
            };
            self.memory = try .take(gpu, needs, &.{ seen_by_both | wanted, seen_by_both });
            try vk.check(device.BindBufferMemory(gpu.device, self.handle, self.memory.handle, 0));

            var start: ?*anyopaque = null;
            try vk.check(device.MapMemory(gpu.device, self.memory.handle, 0, size, 0, &start));
            self.items = @as([*]T, @ptrCast(@alignCast(start.?)))[0..count];
            self.address = @fromBackingInt(device.GetBufferDeviceAddress(gpu.device, &.{
                .sType = c.VK_STRUCTURE_TYPE_BUFFER_DEVICE_ADDRESS_INFO,
                .buffer = self.handle,
            }));
            return self;
        }

        /// Holds `items` for the GPU. There is always room for one, because Vulkan has no empty buffers.
        pub fn with(gpu: *Gpu, items: []const T) !Self {
            const self: Self = try .init(gpu, @max(1, items.len), .gpu);
            @memcpy(self.items[0..items.len], items);
            return self;
        }

        /// Whoever is still reading it may finish.
        pub fn free(self: Self, gpu: *Gpu) void {
            gpu.leave(.{ .buffer = self.handle });
            gpu.leave(.{ .memory = self.memory });
        }
    };
}

const on_the_card = c.VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT;

const any_use = c.VK_BUFFER_USAGE_STORAGE_BUFFER_BIT |
    c.VK_BUFFER_USAGE_INDEX_BUFFER_BIT |
    c.VK_BUFFER_USAGE_INDIRECT_BUFFER_BIT |
    c.VK_BUFFER_USAGE_SHADER_DEVICE_ADDRESS_BIT |
    c.VK_BUFFER_USAGE_TRANSFER_DST_BIT |
    c.VK_BUFFER_USAGE_TRANSFER_SRC_BIT;

pub const Image = struct {
    handle: c.VkImage = null,
    memory: Memory = .{},
    view: c.VkImageView = null,
    /// How it is drawn to, when that is in another format.
    drawn_view: c.VkImageView = null,
    width: u32,
    height: u32,
    format: c.VkFormat,

    pub const Settings = struct {
        width: u32,
        height: u32,
        format: c.VkFormat,
        usage: u32,
        samples: u32 = 1,
        levels: u32 = 1,
        /// Drawn to in this one, which has as many bits.
        drawn_format: ?c.VkFormat = null,
    };

    pub fn init(gpu: *Gpu, settings: Settings) !Image {
        var self: Image = .{ .width = settings.width, .height = settings.height, .format = settings.format };
        errdefer self.free(gpu);

        try vk.check(device.CreateImage(gpu.device, &.{
            .sType = c.VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO,
            .flags = if (settings.drawn_format == null) 0 else c.VK_IMAGE_CREATE_MUTABLE_FORMAT_BIT,
            .imageType = c.VK_IMAGE_TYPE_2D,
            .format = settings.format,
            .extent = .{ .width = settings.width, .height = settings.height, .depth = 1 },
            .mipLevels = settings.levels,
            .arrayLayers = 1,
            .samples = settings.samples,
            .tiling = c.VK_IMAGE_TILING_OPTIMAL,
            .usage = settings.usage,
        }, null, &self.handle));

        var needs: c.VkMemoryRequirements = undefined;
        device.GetImageMemoryRequirements(gpu.device, self.handle, &needs);
        self.memory = try .take(gpu, needs, &.{on_the_card});
        try vk.check(device.BindImageMemory(gpu.device, self.handle, self.memory.handle, 0));

        const other_uses = if (settings.drawn_format == null) settings.usage else settings.usage & ~drawn;
        self.view = try self.seenAs(gpu, settings.format, other_uses);
        if (settings.drawn_format) |format| self.drawn_view = try self.seenAs(gpu, format, drawn);
        return self;
    }

    const drawn: u32 = c.VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT;

    fn seenAs(self: *const Image, gpu: *const Gpu, format: c.VkFormat, usage: u32) !c.VkImageView {
        const used = c.VkImageViewUsageCreateInfo{ .sType = c.VK_STRUCTURE_TYPE_IMAGE_VIEW_USAGE_CREATE_INFO, .usage = usage };
        var view: c.VkImageView = null;
        try vk.check(device.CreateImageView(gpu.device, &.{
            .sType = c.VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO,
            .pNext = &used,
            .image = self.handle,
            .viewType = c.VK_IMAGE_VIEW_TYPE_2D,
            .format = format,
            .subresourceRange = allOf(format),
        }, null, &view));
        return view;
    }

    /// Whoever is still reading it may finish.
    pub fn free(self: Image, gpu: *Gpu) void {
        gpu.leave(.{ .view = self.drawn_view });
        gpu.leave(.{ .view = self.view });
        gpu.leave(.{ .image = self.handle });
        gpu.leave(.{ .memory = self.memory });
    }
};

/// Every level of an image.
pub fn allOf(format: c.VkFormat) c.VkImageSubresourceRange {
    return .{
        .aspectMask = if (format == c.VK_FORMAT_D32_SFLOAT) c.VK_IMAGE_ASPECT_DEPTH_BIT else c.VK_IMAGE_ASPECT_COLOR_BIT,
        .levelCount = c.VK_REMAINING_MIP_LEVELS,
        .layerCount = 1,
    };
}

/// One piece of memory, and who took it.
pub const Memory = struct {
    handle: c.VkDeviceMemory = null,
    bytes: u64 = 0,
    who: []const u8 = "",
    is_beside_the_card: bool = false,

    /// Takes the first of `wishes` that the GPU has room for.
    fn take(gpu: *Gpu, needs: c.VkMemoryRequirements, wishes: []const u32) !Memory {
        const flags = c.VkMemoryAllocateFlagsInfo{
            .sType = c.VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_FLAGS_INFO,
            .flags = c.VK_MEMORY_ALLOCATE_DEVICE_ADDRESS_BIT,
        };
        const types = gpu.memory.memoryTypes[0..gpu.memory.memoryTypeCount];

        for (wishes) |wish| for (types, 0..) |kind, i| {
            const fits = needs.memoryTypeBits >> @intCast(i) & 1 == 1;
            if (!fits or kind.propertyFlags & wish != wish) continue;

            var self: Memory = .{
                .bytes = needs.size,
                .who = gpu.who,
                .is_beside_the_card = wishes[0] & ~kind.propertyFlags & on_the_card != 0,
            };
            const result = device.AllocateMemory(gpu.device, &.{
                .sType = c.VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO,
                .pNext = &flags,
                .allocationSize = needs.size,
                .memoryTypeIndex = @intCast(i),
            }, null, &self.handle);
            if (result != c.VK_SUCCESS) continue;

            gpu.account.add(self.who, self.bytes);
            if (self.is_beside_the_card) gpu.account.beside_the_card += self.bytes;
            return self;
        };
        return error.OutOfMemory;
    }

    /// Nothing may be reading it any more.
    pub fn giveBack(self: Memory, gpu: *Gpu) void {
        if (self.handle == null) return;
        device.FreeMemory(gpu.device, self.handle, null);
        gpu.account.take(self.who, self.bytes);
        if (self.is_beside_the_card) gpu.account.beside_the_card -= self.bytes;
    }
};
