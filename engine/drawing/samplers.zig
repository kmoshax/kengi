const vk = @import("vulkan");
const c = vk.c;

/// How pictures are read.
pub const Samplers = struct {
    /// Between pixels and between smaller copies, and not past the edge.
    smooth: c.VkSampler = null,
    /// The share of pixels that are further away, for soft shadows.
    compare: c.VkSampler = null,
    /// Repeated without end, sharp from the side.
    tiled: c.VkSampler = null,

    pub fn init(gpu: *vk.Gpu) !Samplers {
        const smooth = c.VkSamplerCreateInfo{
            .sType = c.VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO,
            .magFilter = c.VK_FILTER_LINEAR,
            .minFilter = c.VK_FILTER_LINEAR,
            .mipmapMode = c.VK_SAMPLER_MIPMAP_MODE_LINEAR,
            .maxLod = c.VK_LOD_CLAMP_NONE,
            .addressModeU = c.VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE,
            .addressModeV = c.VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE,
            .addressModeW = c.VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE,
        };

        var compare = smooth;
        compare.compareEnable = 1;
        compare.compareOp = c.VK_COMPARE_OP_LESS_OR_EQUAL;

        var tiled = smooth;
        tiled.addressModeU = c.VK_SAMPLER_ADDRESS_MODE_REPEAT;
        tiled.addressModeV = c.VK_SAMPLER_ADDRESS_MODE_REPEAT;
        tiled.anisotropyEnable = 1;
        tiled.maxAnisotropy = if (gpu.strong) 8 else 2;

        return .{ .smooth = try make(gpu, smooth), .compare = try make(gpu, compare), .tiled = try make(gpu, tiled) };
    }

    fn make(gpu: *vk.Gpu, info: c.VkSamplerCreateInfo) !c.VkSampler {
        var sampler: c.VkSampler = null;
        try vk.check(vk.device.CreateSampler(gpu.device, &info, null, &sampler));
        return sampler;
    }

    pub fn free(self: Samplers, gpu: *vk.Gpu) void {
        for ([_]c.VkSampler{ self.smooth, self.compare, self.tiled }) |sampler| vk.device.DestroySampler(gpu.device, sampler, null);
    }
};
