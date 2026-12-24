# Rendering: what to build, and why

Study of other engines' source code, 2026-12-24. Marks: **[R]** I read it in the code. **[D]** the project's own documents state it.
**[I]** my inference or advice. No engine was built or run, and nothing here was measured on our two GPUs.

## Recommendation

One fixed frame, written by hand in order, the same on both GPUs. Only the passes that *produce* shadow, bounce light and
reflections differ; the lighting pass reads the same inputs everywhere. **[I]**

| # | Pass | RTX 4050 | Intel |
|---|---|---|---|
| 1 | Upload, skin characters | also update the ray-tracing scene | same |
| 2 | Bounce light | update some light probes with rays | read probes baked on the RTX card |
| 3 | Cull on the GPU, draw G-buffer + depth + motion | same | same |
| 4 | Lists of lights and decals per screen tile | same | same |
| 5 | Shadows | one sun ray per pixel; rays for the strongest few lamps | 3 sun cascades; small atlas for the nearest few lamps |
| 6 | Ambient occlusion, half size | same, plus reflection rays | same, reflections from one environment map |
| 7 | **Lighting: one compute pass** | same | same |
| 8 | Sky, fog, then particles and glass | same | same |
| 9 | Temporal anti-aliasing | at 1080p | also upscales from a lower size |
| 10 | Exposure, bloom, film curve, interface | same | same |

The three choices that matter most:
1. **No frame graph.** A hand-written frame with a few global barriers, GPU pointers for buffers and one texture table, as niagara does.
2. **Compact G-buffer, one compute lighting pass**, so there is one place where light is calculated and one material shader to maintain.
3. **Light probes: live on RTX, baked file on Intel.** Two engines already ship this split, and both GPUs then share one lookup.

The goal is 16.6 ms. Starting targets for the RTX card **[I, not measured]**: G-buffer 2, shadows 2, probes 1.5, reflections 2, occlusion 0.5,
lighting 1.5, sky/fog/particles 1.5, anti-aliasing and finish 1.5 = 12.5 ms, leaving room for bad moments. Put GPU timers on screen before adding features.

## What our machine offers

Read with `vulkaninfo` here, not from the engines.

| | RTX 4050 Laptop | Intel RPL-P (Mesa 26.3.3) |
|---|---|---|
| Ray query, mesh shaders, unified image layouts | yes | **no** |
| Descriptor heap, draw-indirect-count, buffer addresses, min/max sampler, 256-byte push constants | yes | yes |

Installed Slang 2026.18.2: a small test using `DescriptorHandle<Texture2D>` compiled to classic bindless sets by default and to
`SPV_EXT_descriptor_heap` with `-capability spvDescriptorHeapEXT`. The heap version and a ray-query test passed `spirv-val`. Not run on a GPU.

## Topics

### 1. Frame and barriers
- **[R]** niagara keeps every image in the GENERAL layout, moves them there once per frame, then uses only stage-to-stage memory barriers. One queue, one command buffer, timestamps around each phase: [niagara.cpp](https://github.com/zeux/niagara/blob/4a6e611ffe68ecdead6ca86b665dd9cf0093b472/src/niagara.cpp), [resources.cpp](https://github.com/zeux/niagara/blob/4a6e611ffe68ecdead6ca86b665dd9cf0093b472/src/resources.cpp).
- **[R]** Godot orders passes and barriers automatically: [rendering_device_graph.cpp](https://github.com/godotengine/godot/blob/1d0a6fe97e8e19781f4915dafa6f745f795ce73e/servers/rendering/rendering_device_graph.cpp), about 2,900 lines. O3DE describes passes as data: [FrameGraphCompiler.cpp](https://github.com/o3de/o3de/blob/0d92ef7779ab6fbe6c5346636ed92a4ede04d77d/Gems/Atom/RHI/Code/Source/RHI/FrameGraphCompiler.cpp), [MainPipeline.pass](https://github.com/o3de/o3de/blob/0d92ef7779ab6fbe6c5346636ed92a4ede04d77d/Gems/Atom/Feature/Common/Assets/Passes/MainPipeline.pass). Wicked orders by hand over three queues: [wiRenderPath3D.cpp](https://github.com/turanszkij/WickedEngine/blob/810308b42b433ff5f7525ddf731dcbb179caafc8/WickedEngine/wiRenderPath3D.cpp).
- **[I]** Graphs pay off when users add their own passes. We have no such users and about 15 passes.
- **[I] Risk:** Intel does not report unified image layouts. GENERAL is legal there but may lose compression. Measure; if it costs, give depth and the big colour targets proper layouts by hand.
- **Build first:** one function per pass, one `barrier(from, to)` helper, two frames in flight.

### 2. Bindless and memory
- **[R]** niagara puts all textures in one descriptor heap of 65,536 entries and falls back to an ordinary bindless set. Its memory code is a sample: one allocation per resource and waits on upload. Do not copy that part.
- **[R]** Wicked indexes everything with integers, frees slots only after the frames in flight finish, and writes straight to GPU memory on shared-memory chips: [wiGraphicsDevice_Vulkan.cpp](https://github.com/turanszkij/WickedEngine/blob/810308b42b433ff5f7525ddf731dcbb179caafc8/WickedEngine/wiGraphicsDevice_Vulkan.cpp), [globals.hlsli](https://github.com/turanszkij/WickedEngine/blob/810308b42b433ff5f7525ddf731dcbb179caafc8/WickedEngine/shaders/globals.hlsli).
- **[I]** Buffers by pointer only, from one `Frame*` push constant (`engine/draw/shaders/` already does this). Textures through `DescriptorHandle`, so moving to the heap later is a compiler flag plus host code, not a shader rewrite.
- **Build first:** a few large memory blocks, a per-frame upload ring, and a list of things to free two frames later. Entry 0 is a visible "missing" texture.

### 3. GPU culling and drawing
- **[R]** niagara draws what was visible last frame, builds a depth pyramid, tests the rest, then draws what newly appeared. The same shader writes plain indexed draws or mesh-shader work: [drawcull](https://github.com/zeux/niagara/blob/4a6e611ffe68ecdead6ca86b665dd9cf0093b472/src/shaders/drawcull.comp.glsl), [depthreduce](https://github.com/zeux/niagara/blob/4a6e611ffe68ecdead6ca86b665dd9cf0093b472/src/shaders/depthreduce.comp.glsl), [clustercull](https://github.com/zeux/niagara/blob/4a6e611ffe68ecdead6ca86b665dd9cf0093b472/src/shaders/clustercull.comp.glsl). 16-byte vertices, up to 8 levels of detail, meshlets of 64 vertices and 96 triangles.
- **[R]** Bevy goes further, towards Nanite, with tiny triangles drawn in compute: [meshlet/](https://github.com/bevyengine/bevy/tree/d2fc31555b83946e641488450dc06eb7e3c47538/crates/bevy_pbr/src/meshlet). Too much for the first map **[I]**.
- **[I]** Use `vkCmdDrawIndexedIndirectCount` on both GPUs, one code path. Mesh shaders would need a second path, because Intel lacks them; reconsider for the city.
- **Build first:** frustum test in compute. Add the two-phase depth test once real map geometry shows it is needed.

### 4. Sun shadows
- **[R]** RTX: niagara traces one jittered ray per pixel, optionally half of them, then a depth-aware blur: [shadow.comp](https://github.com/zeux/niagara/blob/4a6e611ffe68ecdead6ca86b665dd9cf0093b472/src/shaders/shadow.comp.glsl), [shadowblur.comp](https://github.com/zeux/niagara/blob/4a6e611ffe68ecdead6ca86b665dd9cf0093b472/src/shaders/shadowblur.comp.glsl). Solid geometry uses a cheaper mode than cut-out leaves.
- **[D]** kajiya: about 0.52 ms at 1080p on an RX 6800 XT, full resolution with AMD's denoiser: [gi-overview.md](https://github.com/EmbarkStudios/kajiya/blob/9fdec0f074f9f822d395f9cfd041b58749e32303/docs/gi-overview.md).
- **[R]** Intel: Wicked fits cascades to spheres and snaps them to whole texels so edges do not crawl, then takes 16 samples in a disc: `CreateDirLightShadowCams` in [wiRenderer.cpp](https://github.com/turanszkij/WickedEngine/blob/810308b42b433ff5f7525ddf731dcbb179caafc8/WickedEngine/wiRenderer.cpp), [shadowHF.hlsli](https://github.com/turanszkij/WickedEngine/blob/810308b42b433ff5f7525ddf731dcbb179caafc8/WickedEngine/shaders/shadowHF.hlsli).
- **[I]** Level boxes never change after start, so build them once into one acceleration structure; only players and moving objects update. On Intel, redraw the far cascade every few frames; `docs/PARITY.md` lists that as working in the older engine.
- **Build first:** a hard one-ray shadow with no blur. The current single shadow map becomes three cascades.

### 5. Many local lights
- **[R]** Wicked gives each screen tile a bitmask of lights, decals and environment maps, narrowed by a 32-slice depth mask, with separate masks for solid and transparent surfaces: [lightCullingCS.hlsl](https://github.com/turanszkij/WickedEngine/blob/810308b42b433ff5f7525ddf731dcbb179caafc8/WickedEngine/shaders/lightCullingCS.hlsl), read back in [shadingHF.hlsli](https://github.com/turanszkij/WickedEngine/blob/810308b42b433ff5f7525ddf731dcbb179caafc8/WickedEngine/shaders/shadingHF.hlsli).
- **[R]** Godot draws light shapes into 3D clusters instead: [cluster_render.glsl](https://github.com/godotengine/godot/blob/1d0a6fe97e8e19781f4915dafa6f745f795ce73e/servers/rendering/renderer_rd/shaders/cluster_render.glsl). O3DE stores lists per tile: [LightCulling.azsl](https://github.com/o3de/o3de/blob/0d92ef7779ab6fbe6c5346636ed92a4ede04d77d/Gems/Atom/Feature/Common/Assets/Shaders/LightCulling/LightCulling.azsl). Wicked's is the shortest to follow **[I]**.
- **[R]** Ray shadows: Wicked traces at half size, one ray per light, for at most 16 lights, and fully denoises only four: [screenspaceshadowCS.hlsl](https://github.com/turanszkij/WickedEngine/blob/810308b42b433ff5f7525ddf731dcbb179caafc8/WickedEngine/shaders/screenspaceshadowCS.hlsl).
- **[R]** Bevy Solari picks lights at random and leans on a denoiser: [realtime/](https://github.com/bevyengine/bevy/tree/d2fc31555b83946e641488450dc06eb7e3c47538/crates/bevy_solari/src/realtime). Good for thousands of lamps, wrong first step **[I]**.
- **Build first:** 256 lights, 8 words per tile, no shadows. Then shadows for the 4 strongest. Muzzle flashes are ordinary short-lived lights.

### 6. Bounce light and reflections
- **[R]** Wicked's DDGI: a 32×8×32 grid by default. Each probe stores colour as simple harmonics plus a small depth map that limits leaking through walls, moves itself out of walls, and gets more rays when its light is changing. Last frame's probes light this frame's hits, giving many bounces: [ShaderInterop_DDGI.h](https://github.com/turanszkij/WickedEngine/blob/810308b42b433ff5f7525ddf731dcbb179caafc8/WickedEngine/shaders/ShaderInterop_DDGI.h), [rayallocation](https://github.com/turanszkij/WickedEngine/blob/810308b42b433ff5f7525ddf731dcbb179caafc8/WickedEngine/shaders/ddgi_rayallocationCS.hlsl), [raytrace](https://github.com/turanszkij/WickedEngine/blob/810308b42b433ff5f7525ddf731dcbb179caafc8/WickedEngine/shaders/ddgi_raytraceCS.hlsl), [update](https://github.com/turanszkij/WickedEngine/blob/810308b42b433ff5f7525ddf731dcbb179caafc8/WickedEngine/shaders/ddgi_updateCS.hlsl).
- **[R] The Intel fallback:** Wicked saves probes with the scene and loads them again (`DDGI::Serialize`, [wiScene_Serializers.cpp](https://github.com/turanszkij/WickedEngine/blob/810308b42b433ff5f7525ddf731dcbb179caafc8/WickedEngine/wiScene_Serializers.cpp)). O3DE selects live probes when ray tracing exists and baked ones otherwise: [DiffuseProbeGrid.cpp](https://github.com/o3de/o3de/blob/0d92ef7779ab6fbe6c5346636ed92a4ede04d77d/Gems/DiffuseProbeGrid/Code/Source/Render/DiffuseProbeGrid.cpp).
- **[D]** kajiya's sharper method costs 2.3 ms for bounce light, 0.55 ms for its cache and 2.2 ms for reflections, in an 8.4 ms frame on an RX 6800 XT. Its author lists leaks, flicker and noise as open problems. Not for version one **[I]**.
- **[R]** Reflections: Wicked shoots rays only for smooth surfaces, picks texture detail by ray width, then filters over time: [rtreflectionCS.hlsl](https://github.com/turanszkij/WickedEngine/blob/810308b42b433ff5f7525ddf731dcbb179caafc8/WickedEngine/shaders/rtreflectionCS.hlsl).
- **[I]** Baked probes do not see opened doors or muzzle flashes; direct light still does. Keep brightness close on both GPUs, or one player sees into corners where another cannot.
- **Build first:** a debug view of probes as small balls, 64 rays each, a quarter of the probes per frame. Then the file for Intel.

### 7. Ambient occlusion
- **[D]** XeGTAO at 1080p, full size, high quality: 0.56 ms on an RTX 2060 but **2.39 ms on an Intel i7-1195G7** ([readme](https://github.com/GameTechDev/XeGTAO)). So half size on Intel **[I]**.
- **[R]** Bevy's version records blocked directions as bits, which treats thin objects better; 4 to 54 samples per pixel by preset: [ssao.wesl](https://github.com/bevyengine/bevy/blob/d2fc31555b83946e641488450dc06eb7e3c47538/crates/bevy_pbr/src/ssao/ssao.wesl). Wicked's ray version is half size, one ray: [rtaoCS.hlsl](https://github.com/turanszkij/WickedEngine/blob/810308b42b433ff5f7525ddf731dcbb179caafc8/WickedEngine/shaders/rtaoCS.hlsl).
- **Build first:** the bitmask method at half size on both GPUs, applied only to bounce light, never to the sun.

### 8. Anti-aliasing and upscaling
- **[R]** Bevy's TAA is short and complete: nearest-depth motion, sharp history sampling, colour clipping, per-pixel confidence: [taa.wesl](https://github.com/bevyengine/bevy/blob/d2fc31555b83946e641488450dc06eb7e3c47538/crates/bevy_anti_alias/src/taa/taa.wesl).
- **[D]** FSR 2 to 1080p, Quality mode: 0.2 to 1.3 ms across ten AMD cards (fastest RX 7900 XTX, slowest RX 590), 84 to 115 MB depending on mode, open MIT source ([readme](https://github.com/GPUOpen-Effects/FidelityFX-FSR2)). Godot shows how to host it: [fsr2.cpp](https://github.com/godotengine/godot/blob/1d0a6fe97e8e19781f4915dafa6f745f795ce73e/servers/rendering/renderer_rd/effects/fsr2.cpp).
- **[D]** DLSS from 540p to 1080p: 0.60 to 3.96 ms on an RTX 3060 by preset. DLSS Ray Reconstruction (its denoiser): 5.83 ms on an RTX 3060, 1.33 ms on a 4070; our card is not listed ([guides](https://github.com/NVIDIA/DLSS/tree/main/doc)).
- **[I]** The Linux DLSS library alone is 59 MB and the denoiser 48 MB, over the 30 MB limit in `GOAL.md`. Leave DLSS as an optional download.
- **Build first:** our own TAA at 1080p. Motion vectors for every moving thing from day one: adding them later is painful. Then FSR 2 for Intel.

### 9. Sky and fog
- **[R]** Wicked computes the atmosphere into small tables (256×64, 32×32, 192×104) and a 32³ volume for distance haze: [skyAtmosphere.hlsli](https://github.com/turanszkij/WickedEngine/blob/810308b42b433ff5f7525ddf731dcbb179caafc8/WickedEngine/shaders/skyAtmosphere.hlsli). Its height fog is a direct formula with sun glow: [fogHF.hlsli](https://github.com/turanszkij/WickedEngine/blob/810308b42b433ff5f7525ddf731dcbb179caafc8/WickedEngine/shaders/fogHF.hlsli).
- **[R]** Godot's volumetric fog is a 64×64×64 grid by default, reused over time and lit by shadow maps and light clusters: [volumetric_fog_process.glsl](https://github.com/godotengine/godot/blob/1d0a6fe97e8e19781f4915dafa6f745f795ce73e/servers/rendering/renderer_rd/shaders/environment/volumetric_fog_process.glsl).
- **[D]** kajiya: sky about 0.1 ms.
- **Build first:** height fog with sun glow over the present painted sky; then the tables. Volumetric light shafts last.

### 10. Exposure and tone mapping
- **[R]** Wicked builds a 1024-step brightness histogram and eases towards it: [luminancePass1CS.hlsl](https://github.com/turanszkij/WickedEngine/blob/810308b42b433ff5f7525ddf731dcbb179caafc8/WickedEngine/shaders/luminancePass1CS.hlsl), [luminancePass2CS.hlsl](https://github.com/turanszkij/WickedEngine/blob/810308b42b433ff5f7525ddf731dcbb179caafc8/WickedEngine/shaders/luminancePass2CS.hlsl). Bevy ignores the darkest and brightest parts and adapts faster to bright than to dark: [settings.rs](https://github.com/bevyengine/bevy/blob/d2fc31555b83946e641488450dc06eb7e3c47538/crates/bevy_post_process/src/auto_exposure/settings.rs).
- **[R]** Godot has AgX, which keeps hues better in bright light and is its slowest curve **[D]**: [tonemap.glsl](https://github.com/godotengine/godot/blob/1d0a6fe97e8e19781f4915dafa6f745f795ce73e/servers/rendering/renderer_rd/shaders/effects/tonemap.glsl). Bevy uses lookup tables: [tonemapping.wesl](https://github.com/bevyengine/bevy/blob/d2fc31555b83946e641488450dc06eb7e3c47538/crates/bevy_core_pipeline/src/tonemapping.wesl).
- **Build first:** fixed exposure and the present curve with its dither. Later AgX as a formula, and automatic exposure within narrow limits: a shooter must not go blind in a doorway **[I]**.

### 11. Materials
- **[R]** niagara needs two G-buffer colour targets: albedo with emission, and normal with gloss: [mesh.frag.glsl](https://github.com/zeux/niagara/blob/4a6e611ffe68ecdead6ca86b665dd9cf0093b472/src/shaders/mesh.frag.glsl), [mesh.h](https://github.com/zeux/niagara/blob/4a6e611ffe68ecdead6ca86b665dd9cf0093b472/src/shaders/mesh.h). Wicked packs one material struct of small numbers and texture indices: [ShaderInterop_Renderer.h](https://github.com/turanszkij/WickedEngine/blob/810308b42b433ff5f7525ddf731dcbb179caafc8/WickedEngine/shaders/ShaderInterop_Renderer.h).
- **[I]** O3DE's configurable material types serve many teams with an editor; we have neither.
- **Build first:** one struct (colour, roughness, metalness, emission, texture indices) and one shader. G-buffer: colour + metalness, packed normal + roughness, motion, depth.

### 12. Decals
- **[R]** Godot and Wicked treat decals as boxes in the same tile or cluster lists as lights, with fades by angle: [scene_forward_clustered.glsl](https://github.com/godotengine/godot/blob/1d0a6fe97e8e19781f4915dafa6f745f795ce73e/servers/rendering/renderer_rd/shaders/forward_clustered/scene_forward_clustered.glsl), `apply_tiled_decals` in [surfaceHF.hlsli](https://github.com/turanszkij/WickedEngine/blob/810308b42b433ff5f7525ddf731dcbb179caafc8/WickedEngine/shaders/surfaceHF.hlsli). Both pass texture gradients by hand, which a compute pass needs too.
- **Build first:** a ring of 256 bullet marks applied at the start of the lighting pass. The oldest disappears.

### 13. Particles
- **[R]** Wicked runs everything on the GPU with lists of living and dead particles, indirect dispatch and draw, and collisions against the depth buffer: [emit](https://github.com/turanszkij/WickedEngine/blob/810308b42b433ff5f7525ddf731dcbb179caafc8/WickedEngine/shaders/emittedparticle_emitCS.hlsl), [simulate](https://github.com/turanszkij/WickedEngine/blob/810308b42b433ff5f7525ddf731dcbb179caafc8/WickedEngine/shaders/emittedparticle_simulateCS.hlsl), [wiEmittedParticle.cpp](https://github.com/turanszkij/WickedEngine/blob/810308b42b433ff5f7525ddf731dcbb179caafc8/WickedEngine/wiEmittedParticle.cpp).
- **Build first [I]:** one shared pool of 16,384 particles, premultiplied blending, no sorting, soft where they meet walls. Smoke must hide players equally on both GPUs, so its size and density belong to the game, not to the quality setting.

## Licences

"Read" means I opened the licence file. For MIT code: keep the copyright line and licence text with any copied part. This is a reading, not legal advice.

| Project (commit read) | Licence | Reuse |
|---|---|---|
| [Wicked Engine](https://github.com/turanszkij/WickedEngine/blob/810308b42b433ff5f7525ddf731dcbb179caafc8/LICENSE.txt) (810308b) | MIT | yes, with notice; some files carry NVIDIA, AMD or Microsoft notices of their own |
| [Godot](https://github.com/godotengine/godot/blob/1d0a6fe97e8e19781f4915dafa6f745f795ce73e/LICENSE.txt) (1d0a6fe) | MIT | yes, with notice; check the file in [COPYRIGHT.txt](https://github.com/godotengine/godot/blob/1d0a6fe97e8e19781f4915dafa6f745f795ce73e/COPYRIGHT.txt) first (FXAA, SMAA, SSAO, TAA and FSR come from others) |
| [O3DE](https://github.com/o3de/o3de/blob/0d92ef7779ab6fbe6c5346636ed92a4ede04d77d/LICENSE.txt) (0d92ef7) | Apache-2.0 or MIT, your choice | yes, **except** the DiffuseProbeGrid shaders, which include an NVIDIA RTXGI licence |
| [niagara](https://github.com/zeux/niagara/blob/4a6e611ffe68ecdead6ca86b665dd9cf0093b472/LICENSE.md) (4a6e611) | MIT | yes, with notice |
| [kajiya](https://github.com/EmbarkStudios/kajiya/blob/9fdec0f074f9f822d395f9cfd041b58749e32303/LICENSE-MIT) (9fdec0f), [Bevy](https://github.com/bevyengine/bevy/blob/d2fc31555b83946e641488450dc06eb7e3c47538/LICENSE-MIT) (d2fc315) | MIT and Apache-2.0 files | yes, with notice; both contain third-party shaders |
| FSR 2.2, FidelityFX SDK 1.1.4, XeGTAO | MIT | yes, with notice |
| FidelityFX SDK, current main | binary only by default; samples MIT | not as source; use the older versions above |
| NVIDIA DLSS, NRD, RTXDI, SHARC | NVIDIA RTX SDKs licence | restricted: may not be brought under an open-source licence; credits required. Avoid by default |
| Intel XeSS | binary only, unmodified | only as a shipped library |

The address `github.com/WickedEngine/WickedEngine` does not exist; the project is at `github.com/turanszkij/WickedEngine`.

## Build list

Each step ends in something you can see. `engine/draw/shaders/` already has code for the start: boxes, one sun shadow map, painted sky, distance fog, film curve.

1. **Numbers on screen:** GPU time per pass, on both GPUs. Every later step is judged by it.
2. **G-buffer and compute lighting:** same picture, plus keys to view colour, normal, depth and motion.
3. **Ray-traced sun shadow** on RTX: crisp contact, then soft edges. A key switches to the shadow map to compare.
4. **Three cascades** on Intel: sharp near, stable while moving.
5. **TAA:** edges stop crawling; no trails behind a running player.
6. **Meshes, textures, one material:** the first real room.
7. **Lamps in tiles:** a hundred coloured lights; every shot lights the wall.
8. **Bullet marks, then smoke and sparks.**
9. **Ambient occlusion:** corners and feet sit on the ground.
10. **Live probes** on RTX: a red wall tints the floor; closing a door darkens the room.
11. **Baked probes** on Intel: nearly the same room, from a file.
12. **Lamp shadows:** rays for the strongest four; atlas on Intel.
13. **Height fog and computed sky:** time of day changes the whole picture.
14. **Reflections** on RTX: wet floor and metal; environment map on Intel.
15. **Bloom, AgX, limited automatic exposure.**
16. **FSR 2** on Intel, with a render size that adjusts to hold 60 fps.
17. **GPU culling with the depth pyramid**, with a frozen-camera view showing what is skipped. Move it earlier if step 6 is slow.
18. **For the city:** levels of detail, probes that follow the camera, streaming, volumetric fog, then mesh shaders if timers justify a second path.

## Not verified

Any timing on our GPUs; the cost of GENERAL layouts on Intel; descriptor heap running on either driver; probe leaking in our maps; Windows drivers.
