# Parity: what the old engine does, and what kengi has to match

Source: `/home/kmosha/dev/moqaf/engine` (Rust, Bevy 0.20, avian 0.8), read 2026-12-24. Judged by reading code, not by running it.

- **Paths**: `render/sky.rs` means `crates/kengi_render/src/sky.rs`. Shaders are in `assets/shaders/`. `game:` means `../mawkef/crates/`, so it is not in the engine.
- **State**: *working*; *partial* (a gap is named); *stub* (switched on or shown, but does nothing).
- **Origin**: **own** = their code, portable. **Bevy**, **avian**, **lib** = came for free, so it is new work for us. **own+Bevy** = their logic on a library feature.
- **Size**: about 54,000 lines of own Rust, 5,000 of shaders, 12,000 of tests and examples. The game adds 22,500.

## What kengi has of this so far (2026-12-24)
- Drawing: drawing size that keeps up by itself, eye adaptation, film curve, sharpening, glow, sun shadows, bounced light with
  traced rays, contact shading, sun shafts, sky with sun, moon, stars and clouds, our own materials, animated water.
- Characters: VRM 0.x and 1.0 with faces, hair, cloth and constraints; walking, running, crouching, aiming and falling by code.
- World: maps from code or converted, and worlds of blocks that players change.
- Network: the server decides, own movement is predicted, others are shown in the past, rewinding for fair hits, delay and loss tests.
- Work: live game code and shaders, crashes that do not end the match, pictures without a window with times per pass.

People fall as ragdolls, boxes move by physics and bullets leave holes, each simpler than its line below. Everything else is still missing, most
of all sound, menus and text, streaming and Windows.
A box is ticked only when kengi does all that its line says.

## Checklist
### Core and program
- [ ] Entities, systems, schedules, messages, observers: how all game state is held and ordered. working · Bevy · `bevy_ecs`
- [ ] Many threads, parent-child transforms, window, monitors, vsync. working · Bevy, winit · `bevy_tasks`, `bevy_transform`
- [ ] Fixed 64 Hz simulation apart from the picture, smoothed in between. working · Bevy, bevy_transform_interpolation
- [ ] Repeatable random numbers; fast "who is near?" for thousands of objects. working · own · `world/chance.rs`, `world/neighbours.rs`
- [ ] Server without a window; it thins out crowds when too slow. working · own+Bevy · `game:app/src/main.rs`, `world/workload.rs`

### Rendering
- [ ] Vulkan device, memory, shader compiling, pipelines, frame graph. working · Bevy, wgpu, naga
- [ ] GPU-driven drawing, bindless materials, frustum and two-phase occlusion culling. working · Bevy · `render/quality.rs`, `render/weathered.rs`
- [ ] Automatic lighter copies (LOD) of every mesh, made while the game runs, with cross-fade. working · own+meshopt · `render/stand_ins.rs`, `render/model.rs`
- [ ] Skips what is too small to see; fewer draw groups in shadow and depth passes. working · own+Bevy · `render/trifles.rs`, `render/depth_passes.rs`, `render/alike.rs`
- [ ] Temporal smoothing that also upscales. working · own · `render/over_time.rs`, `kengi/over_time.wesl`
- [ ] FXAA and SMAA. working · Bevy · `render/quality.rs`
- [ ] Dynamic resolution that holds a frame rate; frame limit; levels Low to Ultra. working · own · `render/pace.rs`, `render/quality.rs`
- [ ] Eye adaptation with local lifting of shade. working · own · `render/adapt.rs`, `kengi/adapt.wesl`
- [ ] Film curve, sharpening, grain, vignette, fades, camera shake. working · own+Bevy (AgX) · `render/screen.rs`, `finish.rs`, `shake.rs`
- [ ] Bloom, motion blur, depth of field (photo mode only). working · Bevy · `render/quality.rs`, `render/photo.rs`
- [ ] Cheap second cameras (mirrors, reflections); interface always at full resolution. working · own · `render/side_view.rs`, `render/interface.rs`
- [ ] Waits for shaders behind a loading screen; keeps compiled ones on disk. partial: that store is for NVIDIA on Linux only · own+Bevy · `render/unfinished.rs`
- [ ] Particles: smoke, sparks, splinters, drops, rings; 16,384 at once; described in data. working · own · `render/effects/`
- [ ] DLSS: the settings page lists it, nothing is built in. stub · `game:screens/src/settings/table.rs`

### Lighting
- [ ] Physically based shading, clustered point, spot and area lights. working · Bevy · `bevy_pbr`
- [ ] Sun shadows in cascades, contact shadows, soft shadows (Ultra). working · Bevy · `render/sky.rs`, `render/quality.rs`
- [ ] Far shadow maps reused for several frames. working · own · `render/held_shadows.rs`
- [ ] Thousands of lamps share a fixed pool of real lights; glow, beams, headlamp cut-off. working · own+Bevy · `render/lamps/`
- [ ] Live reflections: one cube face per frame around the camera. working · own+Bevy · `render/surroundings.rs`, `cube_sides.rs`
- [ ] Bounced light in a 48x16x48 block of probes round the eye; sees only what the cube sees. partial · own · `render/bounce.rs`
- [ ] Ambient occlusion (SSAO). working · Bevy · `render/quality.rs`
- [ ] Soft shade under people and vehicles; simple stand-ins as shadow casters. working · own · `render/body_shade.rs`, `box_shade.rs`, `shadow_only.rs`
- [ ] Ray-traced lighting: not used, although kengi's goal asks for it. absent · see Solari in `docs/BEVY.md`

### Materials
- [ ] Standard material: normal maps, clear coat, light through leaves and cloth. working · Bevy · `StandardMaterial`
- [ ] Weathered material (scratches, rust, mud, dust, wet), chosen by name from the model. working · own+Bevy · `render/weathered.rs`, `render/model.rs`, `kengi/surface.wesl`
- [ ] Skin, cloth, eyes; hair in strips and thin layers. working · own+Bevy · `people_view/material.rs`, `people/flesh.wesl`, `people/hair.wesl`
- [ ] Car paint, glass, lamps, plates and dents in one material. working · own+Bevy · `vehicle_view/material.rs`, `vehicle/coachwork.wesl`
- [ ] Marks on the ground: rubber, ruts, scrapes, glass, oil. Vehicles only. working · own · `vehicle_view/marks/`
- [ ] Decals (bullet holes, posters): feature compiled in, never used. stub · Bevy · `Cargo.toml`
- [ ] Walls, roads, foliage and water surfaces. working, in the game only · `../mawkef/assets/shaders/city/`

### Sky and weather
- [ ] Atmosphere and haze. working · Bevy, with own settings · `render/air.rs`, `render/sky.rs`
- [ ] Sun, moon and exposure follow place and time; clock and weather shared by all systems. working · own · `render/sky.rs`, `render/lens.rs`, `world/clock.rs`
- [ ] Clouds, stars, town glow, cloud shadows on the ground. working · own · `render/dome.rs`
- [ ] Rain, dust, grit; roofs keep things dry; sun shafts between houses. working · own · `render/falling.rs`, `weather.rs`, `shafts.rs`

### World and streaming
- [ ] Streaming by size in 12 grid layers, on a budget; changes last while the program runs. partial: no far view of city blocks, admitted · own · `world/stream.rs`
- [ ] Building ground and walls by code, planned so that nothing overlaps. working · own · `world/build.rs`, `world/plots.rs`
- [ ] Road network with lanes, junctions, routes; traffic lights in step without messages. working · own · `world/roads.rs`, `graph.rs`, `signals.rs`
- [ ] Walking network: pavements, crossings, stairs, doors. A hand-built graph, not a navmesh. working · own · `world/walk.rs`
- [ ] Surface under any point, for steps, dust and tyres. working · own · `world/surface.rs`
- [ ] Water: floating, sinking, currents (simulation only); spawning only where nobody looks. working · own · `world/water.rs`, `world/sight.rs`

### Physics and objects
- [ ] Rigid bodies, contacts, joints, sleeping, layers, ray and shape casts, move-and-slide. working · avian, parry
- [ ] Collision shapes cooked from models into a few convex hulls. working · own · `crates/kengi_vehicle/examples/cook_hulls/`
- [ ] Things as data: parts, substances, ways to use them, inheritance. working · own · `aware/catalog.rs`, `aware/file.rs`
- [ ] Damage from crash energy, by material; parts break, leak, overheat. working · own · `aware/impact.rs`, `state.rs`, `meetings.rs`, `scraping.rs`
- [ ] Use, seats, grips and doors under one set of rules. working · own · `aware/ports.rs`, `aware/doors.rs`
- [ ] Posts and signs that bend and tear off. working · own · `world/anchors.rs`

### Vehicles
- [ ] Driving from parts: engine, gearbox, springs, tyres. working; trailers absent, admitted · own · `vehicle/drive.rs`, `powertrain.rs`, `tyre.rs`
- [ ] Two-wheelers balanced by a rider. working · own · `vehicle/balance.rs`, `vehicle/skill.rs`
- [ ] Dents from a small neural network; parts fall off; cabins flood. working · own · `vehicle/dent.rs`, `debris.rs`, `flood.rs`
- [ ] Wheels, doors, needles, mirrors, smoke, lamps; animals that pull carts. working · own+Bevy · `vehicle_view/`

### Characters and animation
- [ ] Walking, running, stairs, slopes, moving floors. partial: turns to face its movement; no strafe, jump, crouch or prone · own+avian · `people/walker.rs`
- [ ] Ragdoll with muscles, touching real shapes. working · own · `flesh/solver.rs`, `flesh/feel.rs`
- [ ] Losing balance, catching oneself, falling, getting up. working · own · `people/loose/`
- [ ] Wounds per limb, with limping. partial: no health total, no death · own · `people/loose/wounds.rs`
- [ ] Skinning and face shapes on the graphics card. working · Bevy · `people_view/figure.rs`
- [ ] Playing recorded movement; Bevy's animation player is not used. partial: no strafe, weapon or crouch recordings · own · `people_view/motion/recordings.rs`
- [ ] Movements that change without fading (inertia). working · own · `people_view/motion/inertia.rs`
- [ ] Feet planted on real ground. working · own · `people_view/motion/feet/`
- [ ] Hands that reach handles and loads; looking; talking faces. working · own · `people/limbs.rs`, `people_view/motion/`
- [ ] Sitting, getting in and out, riding, bending, swimming, carrying, pushing. working · own · `people/posture.rs`, `astride.rs`, `swim.rs`, `carry.rs`
- [ ] Endless different people from a seed, in three detail levels. working · own · `people/look.rs`, `people_view/bake/`, `people_view/figure.rs`

### Crowds, traffic, town life
- [ ] Up to about 1,000 far people in one draw. working · own · `people_view/far_crowd/`
- [ ] Citizens with homes, work, day plans, memory; they avoid each other and cross roads. working · own · `lives/whereabouts.rs`, `town.rs`, `avoid.rs`, `crossing.rs`
- [ ] Traffic that overtakes, gives way and cannot collide by its own rules; its neural correction was not retrained since traffic lights came. partial · own · `traffic/drive.rs`, `shield.rs`, `brain.rs`
- [ ] Combat bots and voice chat. absent

### Audio
- [ ] Sound card output, WAV and OGG decoding. working · Bevy, rodio, cpal
- [ ] Mixer: 64 sounds, limiter, renders without speakers too. working · own · `audio/mix/core.rs`, `audio/desk.rs`
- [ ] Direction, distance, Doppler, muffling, sound delay, sound round corners. working · own · `audio/ear.rs`, `desk.rs`, `corners.rs`
- [ ] Echo by distance to the nearest walls; street shaped, no indoor rooms. partial · own · `audio/mix/space.rs`
- [ ] Steps, blows and scrapes by material; blended engines; music, ambience, weather. working · own · `audio/steps.rs`, `blows.rs`, `rubs.rs`, `around.rs`, `mix/engine.rs`

### Network
- [ ] UDP connection and channels; copying entities to clients. working · lib (renet, bevy_replicon) · `net/protocol.rs`
- [ ] Server decides; numbered input, repeated against loss. partial: walking carries only a direction, no aim, jump or fire · own · `net/steer.rs`
- [ ] Own movement predicted and corrected smoothly; nearby vehicles too, but only while driving. partial · own · `net/foresee.rs`
- [ ] Others shown slightly in the past, 70 to 350 ms by line quality. working · own · `net/clock.rs`, `net/track.rs`
- [ ] Positions packed into about 16 bytes; ragdolls shown to others. working · own · `net/frame.rs`, `net/limp.rs`
- [ ] Players hear only of what is near (64 m squares, 192 m or more); events reach those concerned. working · own · `net/window.rs`, `net/events.rs`
- [ ] Host, join by address, leave. partial: no login check, server list or reconnecting · own · `net/session.rs`
- [ ] Rewinding for fair hits, spectating, chat, score. absent

### UI and input
- [ ] Layout, text shaping, Arabic and right-to-left, text fields. working · Bevy, parley · `bevy_ui`, `bevy_text`
- [ ] Theme, panels, gauges, toasts, tips, sliders, lists. working · own+Bevy · `ui/theme.rs`, `surface.rs`, `range.rs`, `toast.rs`
- [ ] Menus by mouse, keyboard or gamepad. working · own · `ui/focus.rs`
- [ ] Two languages, digits, mirrored layout; every screen size; larger text. working · own · `ui/lang.rs`, `mirror.rs`, `fit.rs`
- [ ] Keyboard, mouse, gamepad. working · Bevy, gilrs
- [ ] Rebindable actions; key pictures follow the device. working · own · `ui/actions.rs`, `ui/device.rs`, `ui/prompt.rs`
- [ ] Gamepad shake. partial: never felt by anyone · own · `play/rumble.rs`
- [ ] First- and third-person cameras. working · own · `play/eyes.rs`
- [ ] Settings, map, HUD, pause, loading screen. working, in the game only · `game:screens/src/`

### Saving
- [ ] Saved games. Not an engine feature. working, in the game only · `game:rules/src/save.rs`

### Assets and import
- [ ] glTF, PNG, KTX2, font and sound loading in the background. working · Bevy
- [ ] Stacked asset folders (engine, game, mods), zstd packing. working · own · `aware/mounts.rs`, `render/mounted.rs`
- [ ] Texture cooking to BC7, BC5 and BC4 with mip levels. working · own + lib · `tools/cook/`
- [ ] Python and shell scripts for people, vehicles and signs. working · own · `tools/art/`
- [ ] Release folder. partial: Linux only, no Windows script found · own · `../mawkef/tools/release.sh`

### Tools and debugging
- [ ] Models, pictures and shaders reload when saved; RON data does not. partial · own+Bevy · `render/mounted.rs`, `aware/mounts.rs`
- [ ] Pictures from a script, without a window, with times per pass. working · own · `render/stage.rs`, `tools/photo.sh`
- [ ] Frame cost and graphics memory report; finds flashing light in films. working · own+Bevy · `render/cost.rs`, `render/memory.rs`, `tools/flashes.py`
- [ ] Measures whether bodies move in a human way, and finds people and cars that pop in. working · own · `people_view/checkup/`, `lives/inspector/`
- [ ] Two-player tests with delay and loss. working · own · `crates/kengi_net/tests/together.rs`
- [ ] Live game code, crash isolation, scripting. absent: a change means a rebuild

### Missing in the old engine, needed for GOAL.md
Weapons, hitscan and grenades, recoil and spread, aiming, health and death, respawn, strafing, jumping, crouching, bullet holes,
rewinding for fair hits, bots that fight, indoor navigation, spectating, score, chat, server list, Windows build, ray tracing.

## 1. Worth porting
| Idea | Where | Why |
|---|---|---|
| Client clock steered by the server's spare input | `net/steer.rs` | little delay on good lines, no gaps on bad ones |
| Prediction corrected as a debt paid off smoothly | `net/foresee.rs` | corrections without visible jumps |
| Shown time that adapts to uneven arrivals | `net/clock.rs`, `net/track.rs` | needed before hits can be rewound |
| Soft-step ragdoll, 16 limbs, 8 slices | `flesh/solver.rs` | uses only maths and entity types of Bevy; good deaths |
| Inertial transitions, planted feet | `people_view/motion/inertia.rs`, `motion/feet/` | natural movement with few recordings |
| Temporal upscaling with dynamic resolution | `kengi/over_time.wesl`, `render/pace.rs` | helps reach 60 fps, above all on the Intel GPU |
| Automatic LOD with an error limit | `render/stand_ins.rs` | no hand-made copies; better done when cooking |
| Eye adaptation from one table | `render/adapt.rs`, `kengi/adapt.wesl` | large part of the good look |
| Lamp pool, held shadow maps | `render/lamps/pool.rs`, `render/held_shadows.rs` | many lights at a fixed price |
| Bounced light from the camera cube | `render/bounce.rs`, `kengi/bounce.wesl` | fallback for GPUs without ray tracing |
| Substances drive damage, sound, effects | `assets/data/substances.ron`, `aware/impact.rs` | bullets need the same table |
| Sound round corners, wall echo | `audio/corners.rs`, `audio/mix/space.rs` | hearing enemies matters in a shooter |
| Window-less pictures and movement checks | `render/stage.rs`, `people_view/checkup/` | lets agents judge their own work |
| Convex hull cooker | `kengi_vehicle/examples/cook_hulls/` | clean collision from any model |
| Later: streaming, traffic shield, tyres, far crowd | `world/stream.rs`, `traffic/shield.rs`, `vehicle/tyre.rs`, `people_view/far_crowd/` | open world |

The movement recordings and people come from Microsoft Rocketbox (MIT, see `../docs/credits_people.md`); check each asset's licence before reuse.

## 2. Known problems
Admitted in `docs/ENGINE.md`, `docs/BEVY.md` or comments:
- The processor holds the picture up: about 13 ms to prepare a frame at rush hour. Night costs the graphics card 14 ms against a goal of 11.
- Walkers are one solid piece until something upsets them, so arms pass through walls. Long robes stretch, one jacket gapes.
- Bevy lit surfaces twice from the sun, sparkled in soft light and dropped shaders silently; the engine patches around this.
- Colour and number textures are easily mixed up; the first load of a file decides for everyone.
- Physics touches a hull face only at its first four corners, so hulls need special cooking.
- One server carries about 80 spread-out players and at most 60 fully simulated traffic vehicles.
- Sounds were checked by numbers, not by ear. Gamepad shake strengths are guesses.

Found while reading:
- Connections are unsecured (`net/session.rs`), and the protocol number is fixed at 1, so builds that differ are not told apart unless someone raises it.
- Input is only what vehicles and strolling need. It is a base for a shooter, not a finished one.
- A bad data file often stops the program at start instead of being reported and skipped.

## 3. Suggested order
**Now, for the infantry game (stages in GOAL.md)**
1. *Room*: window, input, Vulkan and Slang, glTF and cooked textures, sun with shadows, tone curve, capsule movement with strafe, jump and crouch, ray and shape casts, UDP with numbered input and prediction, live reload of code and data, pictures without a window.
2. *Duel*: weapon and hit rules, rewinding on the server, health and respawn, surface table, particles, bullet holes, mixer with direction and walls, network tests with delay and loss.
3. *Team*: skinning, recordings with weapons, inertia, planted feet, ragdoll deaths, UI with Arabic, menus, HUD, settings, navigation for bots, collision from models.
4. *Match*: interest windows and packed positions, 64 players, spectating, score, chat, server list, Windows build.
5. *Beauty* (from stage 1 on): temporal upscaling, dynamic resolution, eye adaptation, automatic LOD, occlusion culling, lamp pool, weathered materials, haze, then ray-traced light with the camera-cube light as fallback.

**Later, for an open-world game**
Streaming and far blocks, day and weather, roads and walking networks, vehicles with damage, traffic, citizens, far crowds, endless people, water and swimming, mirrors, save files.

**Skip unless a game asks**: neural dents and drivers, animal gaits, balancing bicycles, repair by hand.
