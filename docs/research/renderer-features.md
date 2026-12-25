# How features plug into a renderer that never names them

Read on 2026-12-25. Our own code was read at `abfe83d`. Other code was read at the commits in the links.
Marks: **[C]** I read it in the code. **[D]** a page, manual or talk says it. **[I]** my own conclusion.
Nothing was built, run or measured. "Feature" here is the same as "piece" in `our-engine.md`.

## What matters for us

1. **Agree on a small contract, not on a plugin system. [I]** A feature answers three questions: what do you draw in this pass, where does
   a ray hit you, and what is the surface at that point. The engine alone does light, fog and film. Every good example below has some
   part of this contract. None has all of it in a small form.
2. **The light must not know what it hit. [I]** It asks `trace(ray)`, and then `surfaceAt(hit)`. Today `light.slang` decodes marks for map
   and block. That is the one thing to change first.
3. **"There are blocks" is used in our shaders as "this is how the world looks". [C]** The sky, the film curve, the lamps and the guessed
   light all test `frame.cells`. A look is data that the game chooses. It is not a question about geometry.
4. **One folder per feature, with its Zig, its GPU structs and its Slang. [I]** Shared folders hold only the contract, the light, the sky and
   the finish. A flat folder with name prefixes is the same thing without the borders.
5. **The list of features stands in exactly one place. [I]** Wicked keeps it in several, and two of them seem to disagree already.
   Zig can walk one list while compiling, and the build can write the Slang from the same list.
6. **Surface patterns are open functions from the game, joined into one `switch`. [I]** So we keep one pipeline and full batching. A closed
   list of patterns pulls the words of games into the engine. Luanti shows it, and our `Surface` enum does the same.
7. **Keep the frame order written by hand. [I]** A graph or a registry pays when strangers add passes. We have no strangers.

The rest is evidence, then three possible shapes and my choice.

## Wicked Engine, the closest look

All links are at commit `810308b`.

### Is the shader folder flat?
**[C]** Yes. [`WickedEngine/shaders`](https://github.com/turanszkij/WickedEngine/tree/810308b42b433ff5f7525ddf731dcbb179caafc8/WickedEngine/shaders)
has 368 files directly in it. The only five subfolders hold code of other people. Prefixes do the work of folders: `object` 31 files,
`emittedparticle` 23, `volumetric` 20, `surfel` 9, `ocean` 9, `hairparticle` 8, `ddgi` 7.

- **Gain [I]:** one include path, and a file is easy to find by name.
- **Cost, names [C]:** a new shader is written by hand in up to five places: the file, the
  [offline compiler](https://github.com/turanszkij/WickedEngine/blob/810308b42b433ff5f7525ddf731dcbb179caafc8/WickedEngine/offlineshadercompiler.cpp)
  (about 305 entries), an enum in `wiEnums.h` (288), a `LoadShader` call in `wiRenderer.cpp` (285), and the project file (312).
- **Cost, rebuilds [C]:** `globals.hlsli` includes
  [`ShaderInterop_Renderer.h`](https://github.com/turanszkij/WickedEngine/blob/810308b42b433ff5f7525ddf731dcbb179caafc8/WickedEngine/shaders/ShaderInterop_Renderer.h),
  and that includes terrain, voxel grid, voxel light and weather. Every shader I followed includes `globals.hlsli`. So a change of the
  terrain struct makes nearly every shader old **[I]**.
- **Reload [C]:** each binary has a saved list of the files it read, and only old ones compile again
  ([`wiShaderCompiler.cpp`](https://github.com/turanszkij/WickedEngine/blob/810308b42b433ff5f7525ddf731dcbb179caafc8/WickedEngine/wiShaderCompiler.cpp), `IsShaderOutdated`).
  Then all pipelines are thrown away. Hair and ocean load their own shaders and listen for the reload themselves. That part is good.

### How do the `ShaderInterop_*.h` files share structs?
**[C]** One header is read by both compilers, with macros that turn `float3` into the C++ type. There is one per feature, and they are small:
[hair](https://github.com/turanszkij/WickedEngine/blob/810308b42b433ff5f7525ddf731dcbb179caafc8/WickedEngine/shaders/ShaderInterop_HairParticle.h) 65 lines, ocean 36, terrain 36, voxel grid 69.

- **Weak [C]:** padding and slot numbers are chosen by hand. The slots of different features overlap. The list of shader types exists twice,
  once for HLSL and once in C++, and only a count protects it.
- **Compared with our `layout.zig` [I]:** ours is safer, because the Slang is generated and the two sides cannot differ. Theirs is cut better.
  We want both: generated, and one small file per feature. Today two agents who add two features meet in `layout.zig` and in `Frame`.

### How does each feature add its data and passes? [C]

| Feature | How it joins | What the middle must know |
|---|---|---|
| Hair | A compute shader writes ordinary vertex buffers. It gets an instance, a geometry and a material like any mesh | A loop in the scene, one in the ray scene, one in the software tree, a flag in the draw call |
| Emitted particles | The same way | The same places again |
| Terrain | Its chunks are ordinary meshes and objects. Its grass is a hair system | Almost nothing in `wiRenderer.cpp`: 6 lines. But the general surface loader blends objects into terrain by name |
| Ocean | Its own draw. Its shader fills the common `Surface`, then calls the common light and fog | Named in `DrawScene`, weather and scene. It is in no list that rays use |
| Voxel grid | One struct in the shared scene. The probes use it to move out of solid places | Named in the shared scene struct and in the probe shader |
| Probes (DDGI), surfels | Passes that `wiRenderPath3D.cpp` calls by name | Their data stands in the shared scene struct |

Files: [`hairparticle_simulateCS.hlsl`](https://github.com/turanszkij/WickedEngine/blob/810308b42b433ff5f7525ddf731dcbb179caafc8/WickedEngine/shaders/hairparticle_simulateCS.hlsl),
[`wiScene.cpp`](https://github.com/turanszkij/WickedEngine/blob/810308b42b433ff5f7525ddf731dcbb179caafc8/WickedEngine/wiScene.cpp#L5511) from line 5511,
[`oceanSurfacePS.hlsl`](https://github.com/turanszkij/WickedEngine/blob/810308b42b433ff5f7525ddf731dcbb179caafc8/WickedEngine/shaders/oceanSurfacePS.hlsl),
[`surfaceHF.hlsli`](https://github.com/turanszkij/WickedEngine/blob/810308b42b433ff5f7525ddf731dcbb179caafc8/WickedEngine/shaders/surfaceHF.hlsli#L830) line 830,
[`ddgi_updateCS.hlsl`](https://github.com/turanszkij/WickedEngine/blob/810308b42b433ff5f7525ddf731dcbb179caafc8/WickedEngine/shaders/ddgi_updateCS.hlsl#L195) line 195.

### What does `wiRenderer.cpp` know that it should not?
**[C]** It has 20,133 lines. Lines that name a feature: surfels 157, impostors 119, voxel light 101, probes 93, weather 84, volumetric clouds 80,
rain 56, gaussian splats 46, hair 39, emitters 37, ocean 28. `DrawScene` has a flag for hair, impostors and ocean, and calls each by name.

There is one open door: `CustomShader`, a name plus one pipeline per pass, chosen by a number in the material. Wicked uses it for its own
hologram. It opens drawing only: not rays, and not light **[I]**.

### How do its rays and probes see every kind of geometry?
**[C]** Everything that rays can see is triangles. With ray hardware they ask the hardware tree and skip everything that is not a triangle.
Without it they build their own tree over all triangles on the GPU. Both ways end in the same step,
[`surface.load(prim, bary)`](https://github.com/turanszkij/WickedEngine/blob/810308b42b433ff5f7525ddf731dcbb179caafc8/WickedEngine/shaders/ddgi_raytraceCS.hlsl#L280).
After it, the probes do not know what they hit.

- **Weak [C]:** `#ifdef RTAPI` is repeated around each trace, instead of one `trace()` that hides it.
- **Weak [C]:** hair and particle trees are updated or built again every frame.
- **Probably a bug, seen by reading and not by running [I]:** the software tree
  [numbers particles](https://github.com/turanszkij/WickedEngine/blob/810308b42b433ff5f7525ddf731dcbb179caafc8/WickedEngine/wiGPUBVH.cpp#L219) as
  `objects + i`, the same as hair. The [scene](https://github.com/turanszkij/WickedEngine/blob/810308b42b433ff5f7525ddf731dcbb179caafc8/WickedEngine/wiScene.cpp#L5656)
  stores them at `objects + hairs + i`. With hair in the world, rays would read the wrong instance. This is what a list kept in many places costs.

### Take, do better, avoid [I]
- **Take:** the step from a hit to a surface; one small struct file per feature; `Surface` filled by the feature and lit by the engine;
  features that own their shaders; the voxel grid that helps probes out of walls.
- **Do better:** generate the shared structs; one list of features; one `trace()`; a border that the build checks, not a prefix.
- **Avoid:** one header that everybody includes; feature flags inside the common surface loader; a scene struct with a field per feature by hand.

## (a) Light that does not care about geometry

- **Falcor**, NVIDIA's research renderer, also in Slang, is the best match. **[C]** Light code sees only
  [`ISceneRayQuery`](https://github.com/NVIDIAGameWorks/Falcor/blob/759aad033ff610fb0d82c74f7e0a508d0096d5f2/Source/Falcor/Scene/SceneRayQueryInterface.slang):
  one function for the nearest hit, one for "is the way free". Behind it, [one ray query](https://github.com/NVIDIAGameWorks/Falcor/blob/759aad033ff610fb0d82c74f7e0a508d0096d5f2/Source/Falcor/Scene/RaytracingInline.slang#L113)
  finds triangles in hardware, and boxes that hold curves, displaced triangles or distance fields. For a box it calls the code of that kind.
  Kinds that the scene does not have are not compiled.
  - **Weak [C]:** the list of kinds is closed, and the same `switch` is written three times in that one file. We would generate it.
- **RTXGI**, the probe library, cuts even cleaner. **[D]** The application traces the rays and writes light and distance into a texture. The
  library only blends that into probes and reads them back ([Integration.md](https://github.com/NVIDIAGameWorks/RTXGI-DDGI/blob/f33e496ca31b3f0eec1c4e2cbaa8bb620e337fa6/docs/Integration.md)).
- **Lumen** without ray hardware turns everything into one distance field, and keeps the light of surfaces in a second cache. **[D]** Skinned
  meshes are not supported in it, and thin walls leak ([Epic's page](https://dev.epicgames.com/documentation/en-us/unreal-engine/lumen-technical-details-in-unreal-engine)).
  - **Lesson [I]:** one stand-in shape for all kinds loses some kinds. Let each kind answer the ray in its own best way. Blocks are the proof:
    walking a grid is fast on Intel too, and needs no tree.
- **Ogre-Next** keeps terrain outside the engine, in a sample. **[C]** But terrain must also throw shadows on everything else, so it
  [injects shader pieces](https://github.com/OGRECave/ogre-next/tree/eabd215893a091d8e5ae5203aea1af4b8f9991a9/Samples/Media/Hlms/Terra/GLSL) into all other materials.
  - **Lesson [I]:** a feature receives light and also blocks it. The contract needs both directions. `trace` and a shadow drawing give the second.

## (b) Surface patterns from outside, still batched

- **Filament [C]:** a material is a file with parameters and one function that fills `MaterialInputs`; the engine owns the light. Even its
  [sky](https://github.com/google/filament/blob/e617d5e7de692885c60b940c521f4a9c4eb25e39/filament/src/materials/skybox.mat) is such a file.
  Each material times each [variant](https://github.com/google/filament/blob/e617d5e7de692885c60b940c521f4a9c4eb25e39/libs/filabridge/include/private/filament/Variant.h)
  is a pipeline. They fight hard to keep variants few. **[I]** Take the function, not the pipelines.
- **Falcor [C]:** materials implement [`IMaterial`](https://github.com/NVIDIAGameWorks/Falcor/blob/759aad033ff610fb0d82c74f7e0a508d0096d5f2/Source/Falcor/Rendering/Materials/IMaterial.slang).
  The host gives Slang the list of types that the scene uses, and Slang writes the `switch`. So one pipeline serves all.
  **[I]** This is the right shape. For us a plain generated `switch` does the same with less machinery.
- **Luanti [C]:** games are Lua and blocks are data. But the ways to draw a block are a closed C++
  [enum of 18](https://github.com/luanti-org/luanti/blob/15baa4508b1ccec45034bf2d054f92c679a78e19/src/nodedef.h#L181), with plantlike, firelike, raillike and torchlike.
  The Lua manual gives games no way to bring a shader. **[I]** Data without an open function turns the wishes of games into engine words.
- **Fyrox [C]:** terrain only pushes geometry and material into a list, and the renderer never sees a terrain. But it
  [copies the material](https://github.com/FyroxEngine/Fyrox/blob/042fed91f5a6a75ba112f97890c633df20581576/fyrox-impl/src/scene/terrain/mod.rs#L2486) with a
  new id for each piece of ground on each collect, so nothing batches **[I]**. Every shader is also written twice, for two backends.
- **three.js [C]:** [`WaterMesh.js`](https://github.com/mrdoob/three.js/blob/0fe7e6bb91025073059da5e532e569a2e0f377a0/examples/jsm/objects/WaterMesh.js) is one file outside
  the renderer. But it returns a final colour and has its own sun, so it ignores the lights of the scene.
  **[I]** A feature should return a surface, never a colour.

**For us [I]:** `make(Spot, inout Surface)` in `map.slang` is already the right function. Only the list is closed. The game should bring a file of
such functions, and the build should number them. Level files should store names and not numbers. Risk: a long `switch` can be slow on a GPU. Measure it.

## (c) Shaders next to their code, fast reload, few pipelines

- **Timberdoodle** is the closest to feature folders. **[C]** Each folder in [`src/rendering`](https://github.com/Ipotrick/timberdoodle/tree/1987cf3b8ddda42585d2470bb5806efbc96c6cae/src/rendering)
  holds C++, HLSL and one shared `.inl` with the structs and what each pass reads and writes. Common shader code is in `shader_lib`.
  - **Weak [C]:** [`renderer.cpp`](https://github.com/Ipotrick/timberdoodle/blob/1987cf3b8ddda42585d2470bb5806efbc96c6cae/src/rendering/renderer.cpp#L192) still lists about 50 pipelines by hand.
- **Daxa**, under it, remembers [per pipeline which files it read](https://github.com/Ipotrick/Daxa/blob/fbfb358c7b416aeb33769a29e4a8dc1bdebb20d6/src/utils/impl_pipeline_manager.cpp#L851). **[C]**
  It checks at most four times a second, and rebuilds only what changed.
- **Mach**, in Zig: [`Sprite.zig`](https://github.com/hexops/mach/blob/4be8e50fc89a532878887dba002f590cc50d8e89/src/gfx/Sprite.zig) and `sprite.wgsl` lie side by side. **[C]**
  A user can bring another shader. Weak: the uniforms are typed twice, and a TODO admits that the order between pipelines cannot be given.
- **sokol-shdc** goes from shader to code: one annotated file, and it writes the structs for C or Zig. **[D]** We go from Zig to Slang.
  **[I]** Both work. Ours fits us, since Zig fills the structs and so should own them.
- **bgfx [C, only the listing]:** each example keeps its code and shaders in one folder. That is easy, since examples share nothing.
- **Slang [D]:** modules can be [compiled once and linked later](https://docs.shader-slang.org/en/latest/external/slang/docs/user-guide/10-link-time-specialization.html),
  also with a type chosen while linking. That saves reading and checking, not the last step to SPIR-V. The page gives no times.

**For us [I]:** today one `slangc` call makes one file, `setShaders` rebuilds all 18 pipelines, and it waits for the GPU **[C]**. Measure that first.
If it is too slow: one output per feature, compiled in parallel, and rebuild only pipelines whose bytes changed.

## The talks: features with a life of their own

- **Destiny (2015).** The slides were too big for my tools, so I know them through [rafx](https://aclysma.github.io/rafx/docs/renderer/renderer_architecture.html), a Rust copy of the idea. **[D]**
  Each kind of thing is a feature that goes through extract, prepare and write. A feature may only read the game while extracting.
  **[C]** In rafx a feature implements [17 functions](https://github.com/aclysma/rafx/blob/bcf91a2d7fc421af55c658afa55fa15fce0058ca/rafx-renderer/src/render_feature_plugin.rs), 9 of them required.
  Even its sky is 9 source files, by the listing. **[I]** That is right for many cores and a big team. For us, `bridge` is already the extract step.
- **Frostbite's frame graph (2017).** **[D]** Their renderer grew from 4 to 15 thousand lines, and teams had to fork it. So each feature became a
  module that declares what it reads and writes ([slides](https://www.slideshare.net/DICEStudio/framegraph-extensible-rendering-architecture-in-frostbite), 9 to 12 and 37).
  **[I]** We are at 377 lines in `renderer.zig`. The illness is real, but the cure is for a later size.
- **Our Machinery.** **[D]** The renderer has no idea of meshes, lights or terrain. A component may draw itself for all views at once, or add
  passes at [named places](https://ruby0x1.github.io/machinery_blog_archive/post/high-level-rendering-using-render-graphs) in the frame ([post](https://ruby0x1.github.io/machinery_blog_archive/post/ecs-and-rendering)).
  **[I]** The cleanest idea of all, and rays are missing from what I read.
- **Stingray.** **[D]** The whole frame is a data file. Its [author names the price](https://bitsquid.blogspot.com/2017/03/stingray-renderer-walkthrough-7-data.html): branches in data are hard to follow,
  and reused targets break unnoticed. **[I]** Keep the frame in code.
- **Unity [C]:** a [`ScriptableRendererFeature`](https://github.com/Unity-Technologies/Graphics/blob/09e812d2cbd497aa507fe67c07319cd9e384388c/Packages/com.unity.render-pipelines.universal/Runtime/ScriptableRendererFeature.cs)
  has two main functions, create and add passes. Small and easy. But it gets the whole renderer in its hands, and only adds passes. **[I]** It cannot tell the light that it exists.
- **Defold [C]:** an extension puts entries into a render list with a callback, and equal keys become one batch
  ([spine](https://github.com/defold/extension-spine/blob/f68748f56187ecb101f66fef07c9c47889b72ef8/defold-spine/src/comp_spine_model.cpp#L1630)). A script draws the list by tag.
  **[I]** The best small runtime version of Destiny's idea.
- **raylib**, by a search in [`rlgl.h`](https://github.com/raysan5/raylib/blob/9ed7871c5f51a6837124bb8f0acddccd8206e274/src/rlgl.h): one batch that is sent when state changes. **[I]** There is no shared light, so nothing to join.
- **Jonathan Blow.** I found no text of their own on this. A blog and a comment report the view that big engines try to serve everybody
  ([comment](https://news.ycombinator.com/item?id=22965897)). Treat that as hearsay.

## Should the engine know "character" or "land"?
**[I]** The middle should not. A feature may, but with technical words. What the GPU sees is a grid of cells, skinned triangles, still triangles
and boxes. Those are ways to store shape, and many games share them. "Land", mood, talk and life bars are words of a game.
So `map`, `land` and `people` should not be fields of `Renderer`, on one level with the light. They are features beside each other, below it.

## Three shapes for our renderer

The contract is the same in A and C. In Slang, for a feature named `blocks`:
```
bool traceBlocks(Ray ray, inout Hit hit);       // Hit: far, feature, item, where. Nothing else.
Surface surfaceOfBlocks(Hit hit);               // colour, normal, roughness, glow. Never light.
```
In Zig: its GPU structs, its list of `Drawing` for `shadow`, `solid` and `clear`, one `update` and one `draw(pass)`.

### A. One closed list, joined while building
`features.zig` holds one tuple of folders. The renderer walks it with `inline for`. The build writes `trace`, `blocked`, `surfaceAt`, the includes and one
pointer per feature in `Frame`. On RTX the generated `trace` can be one ray query, with triangles in hardware and blocks as boxes. On Intel it calls each feature.
- **Gain:** nothing at run time, and a missing function does not compile. A new feature is one folder and one line. `Drawing` and `generate.zig` already are half of it.
- **Cost:** a new feature needs a build of the engine. The generator grows. Errors in generated Slang point to a file that nobody wrote.
- **Cost:** a change of one `trace` compiles all light shaders again.

### B. Everything becomes triangles, as in Wicked
Features write into common tables of instances, geometry and materials.
- **Gain:** one way for rays, culling and drawing. The least shader code.
- **Cost:** blocks change often, and each change means new triangles and a new tree. Intel has no ray hardware, so it needs a software tree over everything.
  We would give up the grid walk, which is the best thing we have for blocks. Water and particles still need their own way.

### C. Features register at run time, as in Destiny, Defold and Our Machinery
- **Gain:** strangers can add features without our source. Parts can be switched while running.
- **Cost:** callbacks, ids, sort keys and order rules, all checked only at run time. The GPU cannot call a callback, so rays still need generated code.
  It is the most code, and it helps people we do not have.

### My choice: A
**[I]** It gives the borders of C without its machinery, and the one ray question of B without its triangles. The shaders must be joined while building in any case,
so a list at run time would only be a second list. If someone outside needs a feature one day, the tuple can come from the game's build. The contract stays.

Take one thing from B: features whose shape really is triangles share one triangle tracer. Then hair or cloth later costs little.

**Order of work.** Each step is useful alone:
1. `Look` as data: colour below the horizon, guessed light, contrast, haze. Fill it on the CPU, also for an eye under water, which is now asked for every pixel.
   This removes `frame.cells` from `sky.slang`, `finish.slang` and most of `light.slang`.
2. `Hit` with `feature` and `item`, then `surfaceAt`. Today lamps, the far sun and mirrors in water call `traceLand` directly **[C]**, so they see blocks only.
   With `blocked` and `trace`, lamps also stop at the walls of a map, and water also mirrors them.
3. Move pipelines out of the one struct into each feature as a list of `Drawing`.
4. Folders, the one list, and one struct file per feature. From here agents can work apart.
5. With the G-buffer from `RENDERING.md`, features stop calling light at all. Only clear things still do, through one `shade(surface)`.
6. Patterns from the game.

**Not solved by this:** clear things of two features that overlap need one common order. Today people come before land, always. When it shows, let features return
entries with a distance and sort them together, as Defold does.

## What was really read
- **Whole:** Wicked's `ShaderInterop.h` and those of hair, terrain, ocean, voxel grid, BVH and ray tracing; four hair shaders, both ocean pixel shaders, `objectVS_common`,
  `bvh_primitivesCS`; rafx's `render_feature_plugin.rs`; Unity's `ScriptableRendererFeature.cs`; our own shaders and the renderer.
- **In part:** Wicked's `wiRenderer`, `wiScene`, `wiGPUBVH`, `wiShaderCompiler`, `ShaderInterop_Renderer.h`, `ddgi_raytraceCS`, `ddgi_updateCS`, `surfaceHF`, `hairparticle_simulateCS`; Falcor, Timberdoodle,
  Daxa, Defold, Fyrox, Luanti, Ogre-Next, Filament, three.js and Mach, in the files linked above.
- **Only searched or listed:** Wicked's `wiTerrain`, `wiRenderPath3D`, `wiHairParticle`, `wiOcean`, `wiEnums`, `raytracingHF`, `surfel_raytraceCS`; raylib, bgfx.
  The Forge: only file names, which show shaders beside their module.
- **Not read:** the Destiny slides, and how Wicked's surfels work inside.
