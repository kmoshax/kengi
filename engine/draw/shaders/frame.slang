// What every shader can reach. gpu.slang holds the structs and numbers, and is made from engine/shared/gpu.zig while building.
#include "gpu.slang"

// Numbered as in engine/draw/bindings.zig.
[[vk::binding(0, 0)]] Texture2D<float4> textures[picture_places];
[[vk::binding(1, 0)]] [[vk::image_format("unknown")]] RWTexture2D<float4> images[picture_places];
[[vk::binding(2, 0)]] SamplerState smooth;
[[vk::binding(3, 0)]] SamplerComparisonState compare;
[[vk::binding(4, 0)]] Texture2D<float4> pictures[];
[[vk::binding(5, 0)]] SamplerState tiled;
