// What every shader can reach. gpu.slang holds the structs and numbers, and is made from layout.zig while building.
__exported import gpu;

/// Whether the GPU has plenty of speed. It is set while a pipeline is made, like the first of `Constants` in drawing/pipelines.zig.
[vk::constant_id(0)] const bool is_strong = true;

// Numbered as in renderer/bindings.zig.
[[vk::binding(0, 0)]] Texture2D<float4> textures[picture_places];
[[vk::binding(1, 0)]] [[vk::image_format("unknown")]] RWTexture2D<float4> images[picture_places];
[[vk::binding(2, 0)]] SamplerState smooth;
[[vk::binding(3, 0)]] SamplerComparisonState compare;
[[vk::binding(4, 0)]] Texture2D<float4> pictures[];
[[vk::binding(5, 0)]] SamplerState tiled;
