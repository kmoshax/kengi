// What the engine hands to the shaders. The structs must match those in engine/, field for field.

struct Box { float3 center; float yaw; float3 size; uint color; float pitch; float3 unused; };

/// Light arriving at one point of the room. `side` holds how it changes with direction: x, y, z. The w parts
/// hold the usual distance to a wall the same way. `ahead` and `back` are the exact distances to the level along
/// x, y and z. Together they stop light from leaking through walls.
/// `tag` says which place it was measured for, because probes move along with the eye in a world of blocks.
struct Probe { float4 all; float4 side[3]; float3 ahead; float count; float3 back; uint tag; };

struct Vertex { float3 position; uint color; float3 normal; uint joints; float2 uv; uint weights; uint unused; };
struct Material { float3 tint; uint kind; };
/// Part of the tree over the map's triangles. With `count` 0 its two children are at `first` and `first + 1`.
struct Node { float3 low; uint first; float3 high; uint count; };
struct Triangle { float3 corner; uint material; float3 u; uint unused0; float3 v; uint unused1; };
struct Lamp { float3 position; float reach; };
/// How one kind of block looks, and one side of one block. engine/land.zig makes the faces.
struct Kind { float3 color; float glow; uint surface; uint3 unused; };
struct Face { uint place; uint look; };
struct Panel { float2 center; float2 size; float3 color; uint unused; };

struct Frame {
    float4x4 view;          // world to screen
    float4x4 sun;           // world to shadow map
    float3 eye;             float time;
    float3 sun_direction;   float day;          // toward the sun or the moon, and how high the real sun is
    float3 right;           float tan_x;
    float3 up;              float tan_y;
    float3 forward;         float shadow_texel;
    Box* boxes;
    Probe* probes;
    int3 grid;              float spacing;      // probes in each direction, and metres between them
    float3 corner;          uint tick;          // the first probe
    uint traced;            uint first;         // boxes that light can hit, and the probes to update now
    uint updates;           uint level;         // `level` boxes never move
    float* adapted;         // how bright the picture is made, and the time that was decided
    // The map, if there is one.
    Vertex* vertices;       Material* materials;
    Node* nodes;            Triangle* triangles;
    Lamp* lamps;            uint lamp_count;    float fresh;    // how much new light a probe takes in
    // The world of blocks, if there is one.
    uint* cells;            Kind* kinds;
    Face* faces;            Panel* panels;
    uint strong;            float panel_top;    // no panel is higher
    int3 size;              uint panel_count;
    int3 window;            float haze;     // the first probe in each direction
    float3 sun_light;       float dust;     // the light of the sun or the moon, and how dusty the air is
    uint2 drawn;                            // the part of the picture that is used
};
/// A character's joints: three rows each, from its resting body to the world.
struct Bone { float4 x; float4 y; float4 z; };
struct Soft { float3 position; float unused0; float3 normal; float unused1; };
struct Toon {
    float4 base;
    float3 shade;       float shift;
    float3 emissive;    float toony;
    float3 rim;         float rim_power;
    float3 matcap;      float rim_lift;
    float3 outline;     float outline_width;
    float rim_mix;      float outline_mix;      float even;     float cutoff;
    float3 scroll;      float bump;
    float4 uv;
    int base_map; int shade_map; int normal_map; int emissive_map; int matcap_map; int rim_map; int shift_map; int width_map; int scroll_map;
    float shift_scale;  uint mode;              int queue;
};
struct Cast { Vertex* vertices; Toon* toons; Bone* joints; Soft* soft; uint soft_first; uint soft_count; uint picture; uint unused; };
[[vk::push_constant]] cbuffer Push { Frame* frame; Cast* cast; uint first_joint; uint toon_index; };

[[vk::binding(0, 0)]] Texture2D<float4> textures[8];
[[vk::binding(1, 0)]] [[vk::image_format("unknown")]] RWTexture2D<float4> images[8];
[[vk::binding(2, 0)]] SamplerState smooth;
[[vk::binding(3, 0)]] SamplerComparisonState compare;
[[vk::binding(4, 0)]] Texture2D<float4> pictures[];
[[vk::binding(5, 0)]] SamplerState tiled;
// Numbered as in `writeSet` in engine/draw.zig.
static const int hdr = 0, shadow_map = 1, depth = 2, air_read = 3, glow_read = 4, screen = 0, air_written = 1, glow_written = 2;
