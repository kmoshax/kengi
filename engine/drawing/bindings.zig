//! What every shader can reach: the images of one picture, the pictures on things, and how they are read.
const std = @import("std");
const shaders = @import("shaders");
const vk = @import("vulkan");
const Picture = @import("picture.zig").Picture;
const Samplers = @import("samplers.zig").Samplers;
const c = vk.c;
const device = vk.device;

const places = shaders.picture_places;
const max_pictures = 1024;

/// Numbered as in shaders/frame.slang.
const Slot = enum(u32) { read, written, smooth, compare, pictures, tiled };

pub const Bindings = struct {
    samplers: Samplers,
    set_layout: c.VkDescriptorSetLayout = null,
    pool: c.VkDescriptorPool = null,
    set: c.VkDescriptorSet = null,
    layout: c.VkPipelineLayout = null,
    pictures: std.ArrayList(vk.Image) = .empty,

    pub fn init(gpu: *vk.Gpu) !Bindings {
        var self: Bindings = .{ .samplers = try .init(gpu) };
        try self.makeSetLayout(gpu);
        try self.makeSet(gpu);

        const pushed = c.VkPushConstantRange{ .stageFlags = c.VK_SHADER_STAGE_ALL, .size = @sizeOf(shaders.Push) };
        try vk.check(device.CreatePipelineLayout(gpu.device, &.{
            .sType = c.VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO,
            .setLayoutCount = 1,
            .pSetLayouts = &self.set_layout,
            .pushConstantRangeCount = 1,
            .pPushConstantRanges = &pushed,
        }, null, &self.layout));
        return self;
    }

    fn makeSetLayout(self: *Bindings, gpu: *vk.Gpu) !void {
        const slots = [_]c.VkDescriptorSetLayoutBinding{
            describe(.read, c.VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE, places, null),
            describe(.written, c.VK_DESCRIPTOR_TYPE_STORAGE_IMAGE, places, null),
            describe(.smooth, c.VK_DESCRIPTOR_TYPE_SAMPLER, 1, &self.samplers.smooth),
            describe(.compare, c.VK_DESCRIPTOR_TYPE_SAMPLER, 1, &self.samplers.compare),
            describe(.pictures, c.VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE, max_pictures, null),
            describe(.tiled, c.VK_DESCRIPTOR_TYPE_SAMPLER, 1, &self.samplers.tiled),
        };
        // Only as many pictures as there are will be filled in.
        var flags: [slots.len]c.VkDescriptorBindingFlags = @splat(0);
        flags[@backingInt(Slot.pictures)] = c.VK_DESCRIPTOR_BINDING_PARTIALLY_BOUND_BIT;
        const about_flags = c.VkDescriptorSetLayoutBindingFlagsCreateInfo{
            .sType = c.VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_BINDING_FLAGS_CREATE_INFO,
            .bindingCount = flags.len,
            .pBindingFlags = &flags,
        };
        try vk.check(device.CreateDescriptorSetLayout(gpu.device, &.{
            .sType = c.VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO,
            .pNext = &about_flags,
            .bindingCount = slots.len,
            .pBindings = &slots,
        }, null, &self.set_layout));
    }

    fn describe(slot: Slot, kind: c.VkDescriptorType, count: u32, sampler: ?*const c.VkSampler) c.VkDescriptorSetLayoutBinding {
        return .{
            .binding = @backingInt(slot),
            .descriptorType = kind,
            .descriptorCount = count,
            .stageFlags = c.VK_SHADER_STAGE_ALL,
            .pImmutableSamplers = sampler,
        };
    }

    fn makeSet(self: *Bindings, gpu: *vk.Gpu) !void {
        const sizes = [_]c.VkDescriptorPoolSize{
            .{ .type = c.VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE, .descriptorCount = places + max_pictures },
            .{ .type = c.VK_DESCRIPTOR_TYPE_STORAGE_IMAGE, .descriptorCount = places },
            .{ .type = c.VK_DESCRIPTOR_TYPE_SAMPLER, .descriptorCount = 3 },
        };
        try vk.check(device.CreateDescriptorPool(gpu.device, &.{
            .sType = c.VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO,
            .maxSets = 1,
            .poolSizeCount = sizes.len,
            .pPoolSizes = &sizes,
        }, null, &self.pool));
        try vk.check(device.AllocateDescriptorSets(gpu.device, &.{
            .sType = c.VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO,
            .descriptorPool = self.pool,
            .descriptorSetCount = 1,
            .pSetLayouts = &self.set_layout,
        }, &self.set));
    }

    pub fn free(self: *Bindings, gpa: std.mem.Allocator, gpu: *vk.Gpu) void {
        for (self.pictures.items) |picture| picture.free(gpu);
        self.pictures.deinit(gpa);
        device.DestroyPipelineLayout(gpu.device, self.layout, null);
        device.DestroyDescriptorPool(gpu.device, self.pool, null);
        device.DestroyDescriptorSetLayout(gpu.device, self.set_layout, null);
        self.samplers.free(gpu);
    }

    /// For everything that is drawn and computed from here on.
    pub fn bind(self: *const Bindings, commands: c.VkCommandBuffer) void {
        for ([_]u32{ c.VK_PIPELINE_BIND_POINT_GRAPHICS, c.VK_PIPELINE_BIND_POINT_COMPUTE }) |point| {
            device.CmdBindDescriptorSets(commands, point, self.layout, 0, 1, &self.set, 0, null);
        }
    }

    pub fn push(self: *const Bindings, commands: c.VkCommandBuffer, what: shaders.Push) void {
        device.CmdPushConstants(commands, self.layout, c.VK_SHADER_STAGE_ALL, 0, @sizeOf(shaders.Push), &what);
    }

    const ReadImages = std.enums.EnumArray(shaders.Read, vk.Image);
    const WrittenImages = std.enums.EnumArray(shaders.Written, vk.Image);

    /// Which image each number stands for. Places without a name of their own get the first one.
    pub fn setImages(self: *Bindings, gpu: *vk.Gpu, read: ReadImages, written: WrittenImages) void {
        for (0..places) |place| {
            self.write(gpu, .read, place, read.values[if (place < read.values.len) place else 0]);
            self.write(gpu, .written, place, written.values[if (place < written.values.len) place else 0]);
        }
    }

    /// The shaders find it at the next number.
    pub fn addPicture(self: *Bindings, gpa: std.mem.Allocator, gpu: *vk.Gpu, picture: Picture) !void {
        const image = try picture.upload(gpu);
        errdefer image.free(gpu);
        _ = try self.add(gpa, gpu, image);
    }

    /// Gives the number at which the shaders find it. It is freed together with everything here.
    pub fn add(self: *Bindings, gpa: std.mem.Allocator, gpu: *vk.Gpu, image: vk.Image) !u32 {
        const number = self.pictures.items.len;
        if (number == max_pictures) return error.TooManyPictures;
        try self.pictures.append(gpa, image);
        self.write(gpu, .pictures, number, image);
        return @intCast(number);
    }

    /// From now on this one has that number.
    pub fn replacePicture(self: *Bindings, gpu: *vk.Gpu, number: usize, picture: Picture) !void {
        const image = try picture.upload(gpu);
        gpu.waitUntilIdle();
        self.pictures.items[number].free(gpu);
        self.pictures.items[number] = image;
        self.write(gpu, .pictures, number, image);
    }

    fn write(self: *Bindings, gpu: *vk.Gpu, slot: Slot, place: usize, image: vk.Image) void {
        const info = c.VkDescriptorImageInfo{ .imageView = image.view, .imageLayout = vk.general };
        device.UpdateDescriptorSets(gpu.device, 1, &.{
            .sType = c.VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET,
            .dstSet = self.set,
            .dstBinding = @backingInt(slot),
            .dstArrayElement = @intCast(place),
            .descriptorCount = 1,
            .descriptorType = if (slot == .written) c.VK_DESCRIPTOR_TYPE_STORAGE_IMAGE else c.VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE,
            .pImageInfo = &info,
        }, 0, null);
    }
};
