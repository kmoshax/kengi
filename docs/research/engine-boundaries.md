# What should an engine know?

Studied 2026-12-25 by reading source, never by running it. What our own engine knows too much about is in `our-engine.md`, and this file uses
its three words: **core**, **piece**, **game**. How pieces join a renderer in detail is in `renderer-features.md`. Networking, entities and
hot reload are in `docs/ENGINES.md`.

- **[C]** I read it in that project's code. **[D]** a page or a person says it. **[I]** my conclusion, not tested.
- Links point to the exact commit I read. No code was copied here.

## 1. Conclusions

1. **You are right: the core should know neither a character nor a land. But they do not belong in the games either.** Both games use people,
   and a world of blocks needs the GPU. They are pieces: they may name the core, the core never names them. Most bad places I
   found in these engines are breaks of that one rule [I].
2. **The core asks questions, it does not know things.** Four are enough: what do you draw at this moment? What does this ray hit? What
   stops this moving box? What fills this point: air, water? Our level of boxes, the map file and the blocks are three answers to the same
   four questions, and a terrain would be a fourth [I].
3. **Fix shared shader data and light first.** These are the two places where features leaked into the core of nearly every engine I read,
   even the most modular ones (section 4). Moving folders is easy, and changes nothing while `Frame` and `light.slang` still name blocks.
4. **Let a piece own its data on the GPU, reached by one address.** Others need a list of slots that all shaders agree on, so each new
   feature edits that list. We already use addresses (`At(T)`), so a piece needs one number and nobody else has to know what is behind it [I].
5. **Join the pieces while compiling, from one list.** No registration, manifests, names in text or graph of passes. Two engines look up
   drawing steps by text and suffer from it. We have no editor and always compile the game, so we need none of that [I].
6. **A surface is numbers, not a name.** Solid, see-through and "how it looks" are three separate facts. The core stores a number, and the
   game says what it means. Today the names `glass` and `water` decide what is solid or see-through, and our shaders know `crate`.
7. **Keep taste out of pieces.** Users of s&box fight with its large ready-made player controller, and Epic is replacing its own. The core gives one
   small move (slide a box along the world), and the game writes the rest in its own code, where agents can change it.
8. **A piece is real only if it can be deleted.** Let `check` also build the engine with an empty list. If that fails, the core knows
   something it should not. I saw no engine that tests this, and it should be cheap for us [I].

For many agents at once, 1, 4 and 5 matter most: a new feature becomes one new folder and one new line, instead of edits in six shared files.

## 2. Where each engine draws the line

| Engine | In the core | Optional | In the game | Verdict [I] |
|---|---|---|---|---|
| Godot 4 | Character body and hair springs, [always built in](https://github.com/godotengine/godot/blob/1d0a6fe97e8e19781f4915dafa6f745f795ce73e/scene/register_scene_types.cpp#L701). Sky, fog and global light are fixed parts of the renderer [C] | [GridMap](https://github.com/godotengine/godot/blob/1d0a6fe97e8e19781f4915dafa6f745f795ce73e/modules/gridmap/grid_map.cpp#L946), its world of blocks, is a module. No terrain | rules | Right about blocks, wrong about hair |
| Bevy | Almost nothing: some 70 crates, each a plugin [C] | everything, also the light | rules, movement | Best line, but the main drawing crate still names many features |
| O3DE | Interfaces, among them [one for terrain](https://github.com/o3de/o3de/blob/bcceb8ed13b18fd7f911cb0717ba71b25fe5e5d8/Code/Framework/AzFramework/AzFramework/Terrain/TerrainDataRequestBus.h) [C] | terrain, hair, people, physics, sky: each a "gem" | rules | Clean folders, heavy glue |
| Stride | Meshes, bones, sprites, fog [C] | particles, UI, audio, physics, voxel light, terrain: [each a plugin](https://github.com/stride3d/stride/blob/ab43b334a7fe8c10fc449cc364de8fe3ff2f0ead/docs/build/plugins.md) | rules | Moved most of them out in October 2026: [#3535](https://github.com/stride3d/stride/pull/3535) |
| s&box | Also [weapons](https://github.com/Facepunch/sbox-public/blob/2f513945c3b74b7c268329a4bbd220e1c2edd93d/engine/Sandbox.Engine/Scene/Components/Game/Weapon/BaseCombatWeapon.cs), ammunition, [factions](https://github.com/Facepunch/sbox-public/blob/2f513945c3b74b7c268329a4bbd220e1c2edd93d/engine/Sandbox.Engine/Scene/Components/Game/Npc/Factions.cs), clothes, terrain, water [C] | shared packages | the rest | Wrong for us. It fits a shop of shared content, where one game's weapon must work in another |
| Quake 3 | Models, curved patches, and [rail and lightning beams](https://github.com/id-Software/Quake-III-Arena/blob/dbe4ddb10315479fc00086f08e25d968b4b43c49/code/cgame/tr_types.h#L66) [C] | none | player movement, bots' decisions, animation | Game split is excellent, but its weapons leaked into the renderer |
| Doom 3 BFG | Models of many kinds, picked [by file ending](https://github.com/id-Software/DOOM-3-BFG/blob/8aef31523b2b259a28e1cfeb4b27481d4b40a289/neo/renderer/ModelManager.cpp#L306) [C] | none | player, animation, reaching with legs | As Quake 3 |
| Unreal | [ACharacter](https://dev.epicgames.com/documentation/en-us/unreal-engine/API/Runtime/Engine/ACharacter) is in the module `Engine`. [Landscape](https://dev.epicgames.com/documentation/unreal-engine/API/Runtime/Landscape?lang=en-US) is a runtime module of its own [D] | many plugins | rules | Epic is building the replacement of its character movement as a plugin |

Three good examples to remember:
- **Bones without people.** Godot's renderer knows a skeleton only as [a number of transforms](https://github.com/godotengine/godot/blob/1d0a6fe97e8e19781f4915dafa6f745f795ce73e/servers/rendering/storage/mesh_storage.h#L219). Doom 3's drawn thing has [an array of joints](https://github.com/id-Software/DOOM-3-BFG/blob/8aef31523b2b259a28e1cfeb4b27481d4b40a289/neo/renderer/RenderWorld.h#L134) and the game fills it [C].
- **Blocks without a renderer that knows them.** GridMap only makes ordinary groups of meshes [C]. That works for it because it needs no light of its own. Ours does, so we need the question about rays.
- **The same movement on both sides.** Quake 3's player movement is game code, and is handed [the engine's trace function](https://github.com/id-Software/Quake-III-Arena/blob/dbe4ddb10315479fc00086f08e25d968b4b43c49/code/game/bg_public.h#L190) [C].
  The engine predicts without knowing what a player is.

## 3. How a feature adds itself to the renderer

| Engine | Mechanism [C] | Good | Bad |
|---|---|---|---|
| Godot | `CompositorEffect`: a callback at [one of five fixed moments](https://github.com/godotengine/godot/blob/1d0a6fe97e8e19781f4915dafa6f745f795ce73e/servers/rendering/rendering_server_enums.h#L643). It [declares what it needs](https://github.com/godotengine/godot/blob/1d0a6fe97e8e19781f4915dafa6f745f795ce73e/servers/rendering/renderer_rd/renderer_scene_render_rd.cpp#L257), such as normals or motion, and only then is it made | few moments, paid only when used | cannot take part in shadows or light |
| Bevy | A `Plugin` adds functions to schedules, ordered [by set](https://github.com/bevyengine/bevy/blob/e715d2d183c4a01b0d105338288f6facd53ae6e8/crates/bevy_core_pipeline/src/schedule.rs#L50) and by function. [bevy_terrain](https://github.com/kurtkuehnert/bevy_terrain/blob/5a88daf4a4199e0d33d960141ff3be9a1147fbf8/src/render/terrain_material.rs) draws in Bevy's own solid phase and reuses its lighting | proves that a stranger can add terrain | much code: [27 KB](https://github.com/bevyengine/bevy/blob/e715d2d183c4a01b0d105338288f6facd53ae6e8/examples/shader_advanced/custom_render_phase.rs) for one extra phase |
| O3DE | A [`FeatureProcessor`](https://github.com/o3de/o3de/blob/bcceb8ed13b18fd7f911cb0717ba71b25fe5e5d8/Gems/Atom/RPI/Code/Include/Atom/RPI.Public/FeatureProcessor.h#L100) has `AddRenderPasses`, `Simulate` and `Render`. Terrain asks to be put [next to "DepthPrePass"](https://github.com/o3de/o3de/blob/bcceb8ed13b18fd7f911cb0717ba71b25fe5e5d8/Gems/Terrain/Code/Source/TerrainRenderer/TerrainFeatureProcessor.cpp#L150) | brings its own passes and shaders | finds the place by text |
| O3DE, rays | A feature [registers a shape](https://github.com/o3de/o3de/blob/bcceb8ed13b18fd7f911cb0717ba71b25fe5e5d8/Gems/Atom/Feature/Common/Code/Include/Atom/Feature/RayTracing/RayTracingFeatureProcessorInterface.h#L149): its name, a shader that says where a ray hits it, and its buffers | **the best idea I found for us** | only for rays, not for movement |
| Stride | A [`RootRenderFeature`](https://github.com/stride3d/stride/blob/ab43b334a7fe8c10fc449cc364de8fe3ff2f0ead/sources/engine/Stride.Rendering/Rendering/RootRenderFeature.cs#L68) for each kind of drawn thing, with `Collect, Extract, Prepare, Draw`. A `SubRenderFeature` adds to one, as skinning does to meshes. A `RenderStage` is a moment. Shaders are classes with slots that others fill | clear phases. Terrain is mostly [a way to move vertices](https://github.com/stride3d/stride/blob/ab43b334a7fe8c10fc449cc364de8fe3ff2f0ead/sources/plugins/BepuPhysics/Stride.Heightfield/HeightfieldDisplacementFeature.cs) in an ordinary material | the base effect still [names skinning and instancing](https://github.com/stride3d/stride/blob/ab43b334a7fe8c10fc449cc364de8fe3ff2f0ead/sources/engine/Stride.Rendering/Rendering/StrideEffectBase.sdfx#L104) in one long `if` |
| s&box | Its new renderer, also Vulkan and Slang, has [a plain list of steps](https://github.com/Facepunch/sbox-public/blob/2f513945c3b74b7c268329a4bbd220e1c2edd93d/engine/Borealis/Pipeline/RenderSystem.Layers.cs#L23). Each says what it reads and writes. Games add an object that draws itself, or commands at a named stage | no graph, still knows what may be skipped or overlap | features are [`internal`](https://github.com/Facepunch/sbox-public/blob/2f513945c3b74b7c268329a4bbd220e1c2edd93d/engine/Borealis/Pipeline/RenderSystem.cs#L177): a game cannot add one |
| s&box, surfaces | A surface is a Slang struct that fills an interface. [The compiler finds which hooks it has](https://github.com/Facepunch/sbox-public/blob/2f513945c3b74b7c268329a4bbd220e1c2edd93d/engine/Borealis.ShaderRuntime/Surfaces/SurfaceHooks.cs#L8): move a vertex, add light, shade all. Its terrain is [one such struct](https://github.com/Facepunch/sbox-public/blob/2f513945c3b74b7c268329a4bbd220e1c2edd93d/game/core/shaders/terrain_surface.shader#L19) | **closest to what we want for looks**: the light never learns the name | nothing for rays that I saw |

## 4. What hurts

**Shared shader data is where features leak.**
- O3DE's core shader file [includes a file of the optional terrain gem](https://github.com/o3de/o3de/blob/bcceb8ed13b18fd7f911cb0717ba71b25fe5e5d8/Gems/Atom/Feature/Common/Assets/ShaderResourceGroups/SceneSrgAll.azsli#L16), with a comment that calls it temporary [C].
- Bevy's shaders share [one closed list](https://github.com/bevyengine/bevy/blob/e715d2d183c4a01b0d105338288f6facd53ae6e8/crates/bevy_pbr/src/render/mesh_view_bindings.rs#L108) that names atmosphere, contact shadows and more [C]. When two parts of the code disagreed about it, programs quit: [#24951](https://github.com/bevyengine/bevy/issues/24951), [#25090](https://github.com/bevyengine/bevy/issues/25090) [D].
- s&box's terrain puts its buffers into [data that every shader of the scene can see](https://github.com/Facepunch/sbox-public/blob/2f513945c3b74b7c268329a4bbd220e1c2edd93d/engine/Sandbox.Engine/Scene/Components/Terrain/Terrain.Rendering.cs#L200), and its comment is unsure whether that is wanted [C].

**Light over the whole scene cannot be a normal plugin.**
- Stride's voxel light ships [its own copy of the main effect](https://github.com/stride3d/stride/blob/ab43b334a7fe8c10fc449cc364de8fe3ff2f0ead/sources/plugins/Voxels/Stride.Voxels/Voxels/GraphicsCompositor/StrideForwardShadingEffectVXGI.sdsl), and digs a private part out of the renderer into a field called [`ShadowMapRenderer_notPrivate`](https://github.com/stride3d/stride/blob/ab43b334a7fe8c10fc449cc364de8fe3ff2f0ead/sources/plugins/Voxels/Stride.Voxels/Voxels/GraphicsCompositor/ForwardRendererVoxels.cs#L32) [C].
- Godot's effects cannot reach the renderer's lights, and a light made outside cannot reach the renderer. Both changes are still open:
  [#100710](https://github.com/godotengine/godot/pull/100710), [#126461](https://github.com/godotengine/godot/pull/126461) [D].
- O3DE's hit shader repeats almost, but not quite, the normal material, so rays see other surfaces than the eye: [#152](https://github.com/o3de/sig-graphics-audio/issues/152) [D].

**Finding things by text breaks late.** O3DE: a picture for a cube map has no step of the expected name, so the feature fails while running, [#14382](https://github.com/o3de/o3de/issues/14382).
Stride lists the same weakness in its new plugins, [#3581](https://github.com/stride3d/stride/issues/3581) [D].

**Ready-made characters are too large to change.**
- s&box's `PlayerController` is [sealed](https://github.com/Facepunch/sbox-public/blob/2f513945c3b74b7c268329a4bbd220e1c2edd93d/engine/Sandbox.Engine/Scene/Components/Game/PlayerController/PlayerController.cs#L10) [C]. Users ask for it as a library they can edit ([#2415](https://github.com/Facepunch/sbox-public/issues/2415)) or inherit
  ([#9958](https://github.com/Facepunch/sbox-public/issues/9958): 90% is fine, the last 10% cannot be reached). It even took the best name, and a contributor answers that renaming would break everything ([#11415](https://github.com/Facepunch/sbox-public/issues/11415)) [D].
- Epic's own page calls its old character movement monolithic. It needs an `ACharacter` and a capsule. The new plugin, Mover, works with
  [any actor and takes new ways to move from other plugins](https://dev.epicgames.com/documentation/en-us/unreal-engine/comparing-mover-and-character-movement-component-in-unreal-engine), but is still experimental [D].

**Named looks never end.** Unreal has [13 shading models](https://dev.epicgames.com/documentation/en-us/unreal-engine/shading-models-in-unreal-engine), among them hair, cloth and eye. Its newer Substrate [replaces the fixed set](https://dev.epicgames.com/documentation/en-us/unreal-engine/overview-of-substrate-materials-in-unreal-engine)
with layers of measured matter [D]. Quake 3 marks surfaces with [metal steps and flesh](https://github.com/id-Software/Quake-III-Arena/blob/dbe4ddb10315479fc00086f08e25d968b4b43c49/code/game/surfaceflags.h#L68). Doom 3 names nine, then leaves [numbers 10 to 15 without a name](https://github.com/id-Software/DOOM-3-BFG/blob/8aef31523b2b259a28e1cfeb4b27481d4b40a289/neo/renderer/Material.h#L308) [C].

**Being optional has a price too.** Stride needed 12 pull requests for its plugins and still lists open work: its UI plugin uses private parts of
graphics, input and games ([#3581](https://github.com/stride3d/stride/issues/3581)). Most of that work is about the editor [I], which we do not have.
Godot's users fear that nobody finds a feature that is left out. A maintainer does not accept that as a reason to build it in
([discussion](https://github.com/godotengine/godot-proposals/issues/445)) [D]. We have no such problem: pieces stay in this repository.

**What Garry's Mod taught s&box.** I found only one clear statement by its maker: work in it was [a dead end for developers](https://frvr.com/blog/sbox-creator-says-garrys-mod-dead-end-for-developers/), so games
made in s&box may be sold on their own [D]. The post on why entities became components does not open without a browser, so I make no claim about it.

## 5. A better idea for kengi [I]

`Land` and `People` in `renderer/` already have nearly the same shape: start, update, draw at a moment, free. That shape is the piece.

Two programs run, so a piece has two halves. Then a change to its picture does not rebuild the game, and the game never needs Vulkan.

```zig
// The list is the only place that names them. The renderer becomes Renderer(pieces), and loops over it while compiling.
pub const pieces = .{ @import("blocks"), @import("people"), @import("map") };

// blocks/picture.zig, in the engine
pub const Data = extern struct { ... };           // its own data on the GPU, behind one address
pub const needs = .{ .nearest_lamps };            // what the core must prepare, and only then does
pub fn update(...) !void                          // before the picture
pub fn draw(..., moment: Moment) void             // shadow, depth, solid, line, clear

// blocks/world.zig, in the game program
pub fn stops(..., box: Box, move: Vector) ?Stop   // for movement
pub fn hit(..., ray: Ray) ?Hit                    // for shots

// blocks/blocks.slang: hit(ray) for light, look(hit) for colour, fills(point) for air or water
```

Where this goes further than the engines above:
- **Leave out what you do not have.** The core asks with `@hasDecl`. It must also refuse a public name that it does not know. Otherwise a
  misspelled `darw` would silently draw nothing.
- **One truth for rays.** A block is hit by a shot in Zig and by light in Slang. These are two functions over the same cells. `check` can send
  the same 1000 rays through both and compare, which I saw in no engine above. A wrong step in one of them is then found at once.
- **The light loses its `enum`.** `boxes, map, blocks` becomes three facts that a piece gives: how large it is, where probes make sense, and
  what changed. `traceMap` and `traceLand` become a generated `hitAnything` that calls each piece in the list.
- **One engine program for all games, for now.** Build all pieces in, and give memory only to those a game uses. A list for each game would
  make a second engine to build and keep. Change that only if the unused pieces cost measurable time or size.

What it costs, honestly:
- A shader with every piece in it tests every piece for each ray. Today that is one check for "no address", so nothing gets worse. Measure
  again at five pieces.
- Blocks have special needs: the sun is found by walking through cells, probes follow the eye. Each must become a general question. If a
  question fits only blocks, it is the wrong question.
- The interface will be wrong the first time. Three users exist today (boxes, map, blocks), so build it from those and not from guesses.

Order of work: (1) numbers instead of names for surfaces, (2) one address for each piece instead of its fields in `Frame` and `Push`,
(3) `hitAnything` in the shader and in `physics`, (4) `draw(moment)` in a loop, (5) memory and packets for blocks out of `bridge` and
`network`, (6) `check` with an empty list. Each step leaves both games working.

## 6. The test for any new thing

Ask 1 to 4 in this order and stop at the first answer. Then ask 5 about every piece, and about everything of a game that the core needs.

1. **Is it a matter of taste?** Speed, colour, what a crate looks like, when a bot runs away. → **game**
2. **Does only one game use it today, and can that game do it itself?** → **game**, until a second game needs *the same*
3. **Can you explain all of it with the core's own words:** byte, tick, key, box, triangle, bone, ray, light, picture? If you must say hair,
   grass or wall → **piece**
4. **Would some game be fine without it?** → **piece**. If every game needs it → **core**
5. **Does the core need its answer** for rays, movement, light or the picture? Then the core gets a *question* without its name, and the piece
   or game gives the answer.

Proof: delete its folder and its line in the list. Everything else must compile.

| Thing | Where | Why |
|---|---|---|
| Character controller | **core**: slide a box, climb a step, stay on the ground. **game**: walk, crouch, jump, speeds | 1. The rules are taste. Quake 3 splits here, and s&box and Unreal show the pain of not splitting |
| Skeleton and skinning | **core**, as bones: transforms and weights | 3, 4. A door or a crane has bones too. No `head` and no `hand` in it |
| Gait (made walking) | **piece** `people` | 3. It says foot and hip. The game gives only speed and what is held |
| Sway of hair and cloth | **piece** `people` | 3. It only turns bones, so the renderer never hears of it |
| Reading VRM | **piece** on top of `people` | 4. Already apart in `vrm/`. It may name `people`, never the other way round |
| Faces and expressions | **piece** `people`. The core only has "points that move by a weight" | 3. Which mood, and when: game |
| Terrain | **nowhere yet**, later a **piece** | 2. Use it as a test on paper: can it be added without touching the core? |
| World of blocks | **piece** `blocks` | 4. One of our two games has none. Gives all four answers |
| Sky, sun, fog | **core**: one far light, exposure, and the questions "what colour is it that way" and "how thick is the air". **piece** `sky`: stars, clouds, sunset | 5. The light needs the colour of the sky, not its reasons |
| Surface patterns such as brick | **game**, as a number and a Slang struct. Those that both games use: a **piece** `surfaces` | 1. Solid, see-through and sound are fields of their own |
| UI panels | **core**: flat shapes and letters over the picture. **piece**: rows, buttons, lists. **game**: what they show | 3, 4. A row is not a fact about pictures |
| Prediction networking | **core** | 4, 5. It runs inside the tick and compares bytes. A piece with much data sends it as named changes, not in a packet that the core knows |
| Bots | **core**: a player without a person, who presses keys. **game**: what they decide. Finding ways: a **piece**, when a game needs it | 1. Quake 3 keeps [decisions in the game](https://github.com/id-Software/Quake-III-Arena/blob/dbe4ddb10315479fc00086f08e25d968b4b43c49/code/game/ai_main.c) too |
| Ray casts | **core** asks and keeps the nearest. Pieces answer | 5. The most important question of all |

## 7. What was read

| Engine | Read | Main files |
|---|---|---|
| Godot 4 | yes | `register_scene_types.cpp`, `grid_map.cpp`, `mesh_storage.h`, `rendering_server_enums.h`, `renderer_scene_render_rd.cpp`, `render_forward_clustered.cpp`, `SConstruct` |
| Bevy | yes, with bevy_terrain and bevy_voxel_world | `schedule.rs`, `mesh_view_bindings.rs`, `mesh.rs`, `material.rs`, `extended_material.rs`, `extract_component.rs`, `terrain_material.rs` |
| O3DE | yes | `FeatureProcessor.h`, `Scene.cpp`, `TerrainFeatureProcessor.cpp`, `HairFeatureProcessor.cpp`, `SkyAtmosphereFeatureProcessor.cpp`, `RayTracingFeatureProcessorInterface.h`, `SceneSrgAll.azsli` |
| Stride | yes | `RootRenderFeature.cs`, `SubRenderFeature.cs`, `SkinningRenderFeature.cs`, `StrideEffectBase.sdfx`, `StrideForwardShadingEffect.sdfx`, `IRenderFeatureProvider.cs`, `HeightfieldDisplacementFeature.cs`, `ForwardRendererVoxels.cs`, `docs/build/plugins.md` |
| s&box | yes (MIT) | `RenderFeature.cs`, `RenderSystem.cs`, `RenderSystem.Layers.cs`, `CustomObject.cs`, `SurfaceHooks.cs`, `Terrain.Rendering.cs`, `TerrainClipmapSceneObject.cs`, `terrain_surface.shader`, `PlayerController.cs`, `BaseCombatWeapon.cs`, `Factions.cs` |
| Quake 3, Doom 3 BFG | headers mostly (GPL, ideas only) | `tr_public.h`, `tr_types.h`, `tr_local.h`, `tr_surface.c`, `surfaceflags.h`, `bg_public.h`; `RenderWorld.h`, `Model.h`, `Material.h`, `ModelManager.cpp`, `Game.h` |
| Unreal | public pages only | the pages linked above |
| Flax | no, only its list of files | |

**Not verified.** Nothing was built or measured, neither here nor in the other engines. Many files were read in part, around the places linked.
Issues show what some users say, not how many. I found no statement by Epic's staff on why `ACharacter` and Landscape are where they are.
s&box's native half is closed. That Slang can join pieces cheaply is a guess: s&box's surfaces suggest it, our own build must prove it.
