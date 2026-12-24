# What kengi should take from other engines

Studied 2026-12-24 by reading source, never by running it. Rendering is left out. What our own older engine offers is in `PARITY.md`.

- **[C]** I read it in that project's code. **[K]** I read it in kengi's code, as it was at 21:14 that day. **[I]** my conclusion, not tested.
- Links point to the exact commit I read. No code was copied here.

## 1. Main recommendations

**kengi's design holds up. Nothing I read argues for changing the language, the server's authority or the event rule.**
Name-matched migration, rewinding and "no events while predicting" are already in `engine/runtime/play.zig`, and are simpler than what the big engines do.

Fix first, all found by reading `engine/` [K], none reproduced by running:

1. **A struct inside an entity can be migrated wrongly.** `describe` in `play.zig` writes only the *name* of a struct type. If its fields change, `adopt` still sees "same type" and copies bytes from the wrong places, and `layout` stays equal, so two different builds count as the same. Describe the struct's fields too.
2. **A crash leaves half a tick behind.** The world is changed in place and the copy from before the tick (`before`) dies with the game program. The event queue also survives, so after a restart events that were already delivered are delivered again. Keep the last good world in shared memory, return to it after a crash, and empty the queue in `attach`.
3. **A bad build stops the match.** `host.zig` ends the old program before the new one has proved itself. Keep the previous binary, and go back to it if the new one fails its first ticks (section 3).
4. **A shot that is too old is judged in the present.** If `seen` is not among the 24 kept ticks, `update` quietly uses the current world, so a slow player suddenly misses. Use the oldest kept tick instead.
5. **Check the tick number in `seen`.** `history[t]` is the world *before* tick `t` runs. If a message sent after tick `t` is called `t`, every rewind is one tick off.
6. **Walking down stairs means falling.** `slide` climbs steps but never holds on to the ground going down. One 0.3 m step at running speed is about 0.17 s in the air [I], with weak steering and no jump. Add a "stay on the ground" move (section 5).

Then build, in this order:

7. Send **the difference from the last message this client confirmed**, not from the previous one, and repeat the last 8 inputs in every packet.
8. Put **delay, jitter, loss and duplicates inside the engine's own socket code**, on by one option, so every bot match can run at 100 ms and 2%.
9. Have clients send a **hash of their predicted player**. On a mismatch, name the field that differed. This finds prediction bugs that agents cannot see.
10. One command that plays a bot match without a window: fixed time step, offscreen pictures, and a mixer that still mixes.

## 2. Project layout and features without boilerplate

| Project | How it does it | Verdict |
|---|---|---|
| s&box | A class that extends `Component` is found by reflection: [TypeLibrary.cs](https://github.com/Facepunch/sbox-public/blob/071e72540f9dade595af4ebc5711b6739a8656e3/engine/Sandbox.Reflection/TypeLibrary/TypeLibrary.cs). Folders are fixed: `Code/`, `Assets/`, `ProjectSettings/`: [project.md](https://github.com/Facepunch/sbox-public/blob/071e72540f9dade595af4ebc5711b6739a8656e3/engine/Launcher/SboxCli/skills/sbox-cli/references/project.md) [C] | best model |
| Stride | An attribute on a component names the system that runs it, which starts when the first such component appears: [EntityManager.cs](https://github.com/stride3d/stride/blob/ab43b334a7fe8c10fc449cc364de8fe3ff2f0ead/sources/engine/Stride.Engine/Engine/EntityManager.cs) [C] | good, needs reflection |
| Godot | A build script finds module folders and writes the list: [modules_builders.py](https://github.com/godotengine/godot/blob/1d0a6fe97e8e19781f4915dafa6f745f795ce73e/modules/modules_builders.py). Each class still registers itself and every method by hand: [class_db.h](https://github.com/godotengine/godot/blob/1d0a6fe97e8e19781f4915dafa6f745f795ce73e/core/object/class_db.h) [C] | avoid the second half |
| O3DE | Every "gem" has a manifest with its dependencies: [gem.json](https://github.com/o3de/o3de/blob/0d92ef7779ab6fbe6c5346636ed92a4ede04d77d/Gems/Multiplayer/gem.json). Networked fields are declared in XML that generates C++: [NetworkTransformComponent.AutoComponent.xml](https://github.com/o3de/o3de/blob/0d92ef7779ab6fbe6c5346636ed92a4ede04d77d/Gems/Multiplayer/Code/Source/AutoGen/NetworkTransformComponent.AutoComponent.xml) [C] | take the idea of field words, avoid the layers |

- **Take:** nothing new is needed. One namespace over all `.game` files, with `game.zig` generated, already beats all four [K].
- **Take from O3DE:** say per field who receives it and whether it is predicted. kengi has `local`. The next word to add is one for "only the owner receives this" (ammunition, `wait`) [I].
- **Avoid:** manifests, plugin systems and project files until there is a second game.
- **First version:** a folder in `games/` for each game, with its `.game` files and `assets/`. No configuration file.

## 3. Hot reload and live state

| Project | When fields change | Worth knowing |
|---|---|---|
| s&box | Fields are matched by name. Same type is copied. A new field gets its start value. A changed type counts as new, with a warning. [DefaultUpgrader.cs](https://github.com/Facepunch/sbox-public/blob/071e72540f9dade595af4ebc5711b6739a8656e3/engine/Sandbox.Hotload/Upgraders/DefaultUpgrader.cs), [AddedFieldInitializers.cs](https://github.com/Facepunch/sbox-public/blob/071e72540f9dade595af4ebc5711b6739a8656e3/engine/Sandbox.Hotload/AddedFieldInitializers.cs) [C] | It walks every object in memory and needs many special cases: [Hotload.cs](https://github.com/Facepunch/sbox-public/blob/071e72540f9dade595af4ebc5711b6739a8656e3/engine/Sandbox.Hotload/Hotload.cs). Its comments admit that fields added in a build that never loaded are missed: [AddedFieldInitializers.cs](https://github.com/Facepunch/sbox-public/blob/071e72540f9dade595af4ebc5711b6739a8656e3/engine/Sandbox.Generator/Processors/AddedFieldInitializers.cs) |
| Godot | Properties are saved by name, then set again: [gdscript.cpp](https://github.com/godotengine/godot/blob/1d0a6fe97e8e19781f4915dafa6f745f795ce73e/modules/gdscript/gdscript.cpp) [C] | If the script does not compile, the saved values wait for the next good version |
| Fyrox | State is turned into bytes, the library is swapped, state is read back: [hotreload.rs](https://github.com/FyroxEngine/Fyrox/blob/042fed91f5a6a75ba112f97890c633df20581576/fyrox-impl/src/engine/hotreload.rs), [dylib.rs](https://github.com/FyroxEngine/Fyrox/blob/042fed91f5a6a75ba112f97890c633df20581576/fyrox-impl/src/plugin/dylib.rs) [C] | It unloads before it knows that the new library loads |
| cr | It does not migrate, it checks the size and address of saved state: [cr.h](https://github.com/fungos/cr/blob/1c3f8302320dee8206cf85d6aeb9e9a9cd78b527/cr/cr.h) [C] | **After a crash it returns to the last version that worked** |
| Stride | Live reload throws "not implemented": [LiveAssemblyReloader.cs](https://github.com/stride3d/stride/blob/ab43b334a7fe8c10fc449cc364de8fe3ff2f0ead/sources/engine/Stride.Debugger/Debugger/LiveAssemblyReloader.cs) [C] | Reload added late does not survive. Keep it in the first design |

- **kengi already has the right answer:** flat fields described in shared memory next to the world they belong to. This avoids s&box's missed-fields problem, because the description belongs to the world and not to the last build [K].
- **Add warnings.** `adopt` is silent when a field's type changed, a field vanished or a capacity shrank. Print one line each: "health was `number`, is now `Health`: reset to 100". A renamed field is reset too, so say so.
- **Add going back.** The compiler writes `game-<n>`, the engine starts it beside the old one, gives it a copy of the world and lets it run one tick. Only then does it switch. Until then the old one keeps playing.
- **Always show which build is running.** s&box warns its own agents that after a failed compile they are still watching the old code (`project.md`, above) [C]. Put the build number and "last compile failed" in every report and screenshot.
- `before`, `history` and `others` live in the game program and are empty after a reload [K]. That is fine: for 0.4 s rewinding has nothing to look at.
- **First version:** items 1 to 3 of section 1 and the warnings. Do not patch single functions as s&box does. Starting a small program again is simpler [I].

## 4. Networking

### Snapshots and differences
- **Quake III:** the server keeps each client's past frames, and sends the difference from the newest one the client confirmed. If there is none, it sends everything. Loss needs no resending: the next packet simply covers more. [sv_snapshot.c](https://github.com/id-Software/Quake-III-Arena/blob/dbe4ddb10315479fc00086f08e25d968b4b43c49/code/server/sv_snapshot.c), [msg.c](https://github.com/id-Software/Quake-III-Arena/blob/dbe4ddb10315479fc00086f08e25d968b4b43c49/code/qcommon/msg.c) [C, ideas only]
- **s&box:** numbers every value change and tracks, per client and value, what was confirmed. It resends after a delay based on the measured round trip: [DeltaSnapshotSystem.cs](https://github.com/Facepunch/sbox-public/blob/071e72540f9dade595af4ebc5711b6739a8656e3/engine/Sandbox.Engine/Scene/Networking/DeltaSnapshots/DeltaSnapshotSystem.cs) [C]. Finer, but far more bookkeeping.
- **O3DE:** each update holds all fields changed since the last confirmed one: [PropertyPublisher.cpp](https://github.com/o3de/o3de/blob/0d92ef7779ab6fbe6c5346636ed92a4ede04d77d/Gems/Multiplayer/Code/Source/NetworkEntity/EntityReplication/PropertyPublisher.cpp) [C].
- **For kengi:** `save` writes one message that is the same for everybody, with fixed places [K]. Keep the last 32 and send each client the difference from the one it confirmed. That is simpler than Quake III, which needs a separate history per client because each sees different things.
- **Numbers [I]:** a player is 69 bytes, so 64 players are 4,416 bytes. That is 4 packets, and with 2% loss about 8% of full messages would arrive incomplete. The difference should usually fit in one packet of 1,200 bytes if only about 15 bytes per player change. Measure this first. Rounding positions to millimetres and angles to 16 bits is the next step.
- **Compare builds on joining.** O3DE sends a hash per component, so the refusal can say *what* differs: [MultiplayerSystemComponent.cpp](https://github.com/o3de/o3de/blob/0d92ef7779ab6fbe6c5346636ed92a4ede04d77d/Gems/Multiplayer/Code/Source/MultiplayerSystemComponent.cpp) [C]. kengi can compare `Shared.fields` the same way.

### Prediction and correction
- **Quake III** runs the same movement code on both sides. Each frame it starts from the newest server state and repeats all unconfirmed inputs. The visible error fades over several frames, and a teleport cancels it: [cg_predict.c](https://github.com/id-Software/Quake-III-Arena/blob/dbe4ddb10315479fc00086f08e25d968b4b43c49/code/cgame/cg_predict.c). Each packet repeats earlier inputs: [cl_input.c](https://github.com/id-Software/Quake-III-Arena/blob/dbe4ddb10315479fc00086f08e25d968b4b43c49/code/client/cl_input.c) [C, ideas only].
- **O3DE** sends the last 8 inputs plus a hash of the predicted result. The server corrects only on a mismatch, at most every 100 ms, and allows a client only a small stock of extra time, which stops speed cheats: [LocalPredictionPlayerInputComponent.cpp](https://github.com/o3de/o3de/blob/0d92ef7779ab6fbe6c5346636ed92a4ede04d77d/Gems/Multiplayer/Code/Source/Components/LocalPredictionPlayerInputComponent.cpp) [C].
- **For kengi:** Quake's method, since `load` then `predict` is exactly that [K]. Use O3DE's hash only as a check that reports. Limit the inputs the server runs per player and second.
- **Moments that happen once:** predicting repeats a tick many times, so sounds and muzzle flashes must be tied to the input number, or they play again on each repeat [I].
- **Jumps:** `between` treats any move over 3 m as a jump [K]. A fast grenade would stutter, and a respawn nearby would glide. Quake III flips a teleport bit ([cg_snapshot.c](https://github.com/id-Software/Quake-III-Arena/blob/dbe4ddb10315479fc00086f08e25d968b4b43c49/code/cgame/cg_snapshot.c)), O3DE counts resets [C]. Add a counter to the entity.

### Lag compensation
- **O3DE** keeps 128 past values per field, and runs a player's whole input at the time that player saw, except for the player's own fields: [RewindableObject.inl](https://github.com/o3de/o3de/blob/0d92ef7779ab6fbe6c5346636ed92a4ede04d77d/Gems/Multiplayer/Code/Include/Multiplayer/NetworkTime/RewindableObject.inl). It also sends how far between two frames the picture was: [NetworkTime.cpp](https://github.com/o3de/o3de/blob/0d92ef7779ab6fbe6c5346636ed92a4ede04d77d/Gems/Multiplayer/Code/Source/NetworkTime/NetworkTime.cpp). Hits test shapes attached to bones: [NetworkHitVolumesComponent.cpp](https://github.com/o3de/o3de/blob/0d92ef7779ab6fbe6c5346636ed92a4ede04d77d/Gems/Multiplayer/Code/Source/Components/NetworkHitVolumesComponent.cpp) [C].
- I found no rewinding in Quake III, s&box's networking or netfox's hitscan weapon ([network-weapon-hitscan-3d.gd](https://github.com/foxssake/netfox/blob/339830e360bb7bda1c5ff4641471f2b91bc690b0/addons/netfox.extras/weapon/network-weapon-hitscan-3d.gd)) [C, by search].
- **For kengi:** the 24 whole-world copies behind `other` are the same idea with less machinery. Two details [I]:
  - `seen` must be the moment that was *drawn*, not the newest message received. Rounded to a tick, the error is at most 5 cm at running speed, so the fraction can wait.
  - 24 ticks are 0.4 s at 60 per second. That covers 100 ms of delay plus smoothing. Going further back mostly means being shot behind cover.
- Note that *everything* `update` reads about others is in the past, not just shots. Players blocking each other would need the present.

### Who receives what, and limits
- **Quake III:** walls hide entities (precomputed visibility), with flags for "everyone" and "only this client". When over the limit it sends less often, never half a picture [C].
- **O3DE:** radius, then nearest first, fewer when loss is high: [ServerToClientReplicationWindow.cpp](https://github.com/o3de/o3de/blob/0d92ef7779ab6fbe6c5346636ed92a4ede04d77d/Gems/Multiplayer/Code/Source/ReplicationWindows/ServerToClientReplicationWindow.cpp) [C]. I saw no rule that favours things that waited long, so far ones could starve [I].
- **s&box:** hides an object only after 2 s out of sight, so nothing flickers at the edge, and makes sure it exists again before updating it: [NetworkObject.cs](https://github.com/Facepunch/sbox-public/blob/071e72540f9dade595af4ebc5711b6739a8656e3/engine/Sandbox.Engine/Scene/Networking/NetworkObject.cs) [C].
- **For kengi:** send all 64 players to everyone, 30 times a second. The price is that a modified client can see through walls, which is acceptable for a private game. The city needs per-client lists, because `save` must fit all entities into 64 KiB and otherwise does not compile [K].

### Clock and transport
- **s&box** plays others back on a clock that follows the fastest deliveries and sizes its buffer by the slowest tenth of recent waits: [SnapshotClock.cs](https://github.com/Facepunch/sbox-public/blob/071e72540f9dade595af4ebc5711b6739a8656e3/engine/Sandbox.Engine/Scene/Networking/DeltaSnapshots/SnapshotClock.cs) [C]. Our old engine has a similar one (`PARITY.md`). Port ours.
- **reliable** (part of yojimbo) shows the smallest useful packet layer: numbers, confirmations, splitting, statistics: [reliable.h](https://github.com/mas-bandwidth/yojimbo/blob/093c26e584452d14bfebd29780f02db89e5ea7e3/reliable/reliable.h). Its simulator delays and drops at the sender: [yojimbo_network_simulator.h](https://github.com/mas-bandwidth/yojimbo/blob/093c26e584452d14bfebd29780f02db89e5ea7e3/include/yojimbo_network_simulator.h) [C].
- **First version:** one UDP socket, a packet number, the newest number received plus 32 bits for those before it, splitting for big messages. Chat and joining: repeat until confirmed, as Quake III does. No library.

**Do not copy** s&box's trust model: the owner's computer sends its own state [C]. That contradicts "the server decides".

## 5. Physics and character movement
- **Jolt** has the clearest character code: move, then *stick to the floor* if the character was on the ground and is not moving up, then try stairs if it got less far than it wanted. It also stops pushing into steep slopes: [CharacterVirtual.cpp](https://github.com/jrouwe/JoltPhysics/blob/f1b2b0a1291ab81529ebe2d1cb1e5783036a4475/Jolt/Physics/Character/CharacterVirtual.cpp) [C].
- **Quake III** clips the speed against up to 5 planes and slides along creases: [bg_slidemove.c](https://github.com/id-Software/Quake-III-Arena/blob/dbe4ddb10315479fc00086f08e25d968b4b43c49/code/game/bg_slidemove.c). Its acceleration only limits speed along the wished direction, which is what allows strafe jumping: [bg_pmove.c](https://github.com/id-Software/Quake-III-Arena/blob/dbe4ddb10315479fc00086f08e25d968b4b43c49/code/game/bg_pmove.c) [C, ideas only]. kengi's `approach` does not allow it. That is a question of feel to settle against the original game.
- **s&box** moves the player as a physics body with step logic around it: [PlayerController.Step.cs](https://github.com/Facepunch/sbox-public/blob/071e72540f9dade595af4ebc5711b6739a8656e3/engine/Sandbox.Engine/Scene/Components/Game/PlayerController/PlayerController.Step.cs) [C]. Hard to repeat exactly while predicting [I]. Avoid.
- **Godot** has collected many special cases for platforms and floors: [character_body_3d.cpp](https://github.com/godotengine/godot/blob/1d0a6fe97e8e19781f4915dafa6f745f795ce73e/scene/3d/physics/character_body_3d.cpp) [C]. Read it when a bug appears, not before.
- **First version:** keep our own `slide` with boxes. Add stick-to-floor, then slopes. Put level blocks in a grid once a map has more than a few hundred, since `slide` and rays now test every block [K]. Consider Jolt (C++, needs a C layer) only for vehicles and loose objects, on the server, outside prediction.

## 6. Animation
- **ozz-animation** is the best to learn from: small independent steps over plain arrays. Sampling, blending with weights per bone and added layers ([blending_job.h](https://github.com/guillaumeblanc/ozz-animation/blob/744eb9d99f606eda849acb0b1204f7a3dc20bca1/include/ozz/animation/runtime/blending_job.h)), two-bone reach ([ik_two_bone_job.h](https://github.com/guillaumeblanc/ozz-animation/blob/744eb9d99f606eda849acb0b1204f7a3dc20bca1/include/ozz/animation/runtime/ik_two_bone_job.h)), aiming ([ik_aim_job.h](https://github.com/guillaumeblanc/ozz-animation/blob/744eb9d99f606eda849acb0b1204f7a3dc20bca1/include/ozz/animation/runtime/ik_aim_job.h)). Its foot example lowers the hips to the lowest foot, then bends the legs: [sample_foot_ik.cc](https://github.com/guillaumeblanc/ozz-animation/blob/744eb9d99f606eda849acb0b1204f7a3dc20bca1/samples/foot_ik/sample_foot_ik.cc) [C].
- **Stride** describes a pose as a short list of push, blend and pop: [AnimationOperation.cs](https://github.com/stride3d/stride/blob/ab43b334a7fe8c10fc449cc364de8fe3ff2f0ead/sources/engine/Stride.Engine/Animations/AnimationOperation.cs) [C]. Easy to generate from our language.
- **s&box** game code only sets named values such as aim angle and speed, and the graph does the rest: [MoveMode.AnimationGraph.cs](https://github.com/Facepunch/sbox-public/blob/071e72540f9dade595af4ebc5711b6739a8656e3/engine/Sandbox.Engine/Scene/Components/Game/PlayerController/Modes/MoveMode.AnimationGraph.cs) [C]. Good separation. The graph itself runs in closed code.
- **Godot's** state machine finds its own path between states: [animation_node_state_machine.cpp](https://github.com/godotengine/godot/blob/1d0a6fe97e8e19781f4915dafa6f745f795ce73e/scene/animation/animation_node_state_machine.cpp) [C]. Powerful in an editor, hard to follow without one. Avoid.
- **First version:** no state machine. The pose is computed in `view` from fields that are sent anyway: legs from velocity relative to yaw, upper body from weapon and pitch, blended by a bone mask. Then add our old engine's inertial transitions and foot planting (`PARITY.md`).
- The server needs a rough pose for hit zones. Use a few boxes derived from `size`, `yaw` and `pitch`, not real bones, so that server and client always agree [I].

## 7. Audio
- **s&box** hands sound state to the mixer thread through three swapped buffers, so neither side waits. A comment records a leak: with no output device the mixer never ran and queues grew: [MixingThread.cs](https://github.com/Facepunch/sbox-public/blob/071e72540f9dade595af4ebc5711b6739a8656e3/engine/Sandbox.Engine/Systems/Audio/MixingThread.cs). It spreads the "is there a wall between?" rays over frames by importance: [SoundSimulationSystem.Occlusion.cs](https://github.com/Facepunch/sbox-public/blob/071e72540f9dade595af4ebc5711b6739a8656e3/engine/Sandbox.Engine/Scene/GameObjectSystems/SoundSimulationSystem.Occlusion.cs) [C].
- **Godot** makes far sounds duller as well as quieter: [audio_stream_player_3d.cpp](https://github.com/godotengine/godot/blob/1d0a6fe97e8e19781f4915dafa6f745f795ce73e/scene/3d/audio_stream_player_3d.cpp) [C].
- **O3DE** puts miniaudio behind a thin layer: [MiniAudioSystemComponent.cpp](https://github.com/o3de/o3de/blob/0d92ef7779ab6fbe6c5346636ed92a4ede04d77d/Gems/MiniAudio/Code/Source/Clients/MiniAudioSystemComponent.cpp) [C].
- **First version:** port our old mixer and use miniaudio only for the sound card and for decoding. Add `play_sound(name, position)` to the language: sent as an event by the server, played at once for the player's own actions. The mixer runs in the engine, so sound survives a game crash.

## 8. UI without an editor
- **Clay** is the closest fit: the interface is described anew each frame, and the result is a flat list of rectangles and texts to draw: [README.md](https://github.com/nicbarker/clay/blob/e6cc36941ab2af5d81107617039d6f527a1c660b/README.md), [clay.h](https://github.com/nicbarker/clay/blob/e6cc36941ab2af5d81107617039d6f527a1c660b/clay.h) [C]. A flat list is just what `Shared` already carries for boxes.
- **s&box** uses HTML-like files with CSS, and rebuilds a panel when a hash of its inputs changes: [Panel.Razor.cs](https://github.com/Facepunch/sbox-public/blob/071e72540f9dade595af4ebc5711b6739a8656e3/engine/Sandbox.UI/Panel/Panel.Razor.cs) [C]. Pleasant to write, but it needs a style engine. Avoid.
- **Godot** mirrors rows for right-to-left languages inside the layout: [box_container.cpp](https://github.com/godotengine/godot/blob/1d0a6fe97e8e19781f4915dafa6f745f795ce73e/scene/gui/box_container.cpp) [C]. Clay's documentation offers only left-to-right and top-to-bottom. For Arabic, mirroring belongs in our layout from day one.
- **First version:** a `hud()` function beside `view()`, with `row`, `column`, `text`, `bar` and `image`. The engine lays it out and draws it. Menus come later, with the same words.

## 9. Asset import and caching
- **Stride** makes a key from the importer version, the settings and the contents of all inputs, also records files it only discovered while importing, and stores results under the hash of their content: [Command.cs](https://github.com/stride3d/stride/blob/ab43b334a7fe8c10fc449cc364de8fe3ff2f0ead/sources/buildengine/Stride.Core.BuildEngine.Common/Command.cs), [CommandBuildStep.cs](https://github.com/stride3d/stride/blob/ab43b334a7fe8c10fc449cc364de8fe3ff2f0ead/sources/buildengine/Stride.Core.BuildEngine.Common/CommandBuildStep.cs) [C]. The importer's own code is not part of the key (that line is commented out), so a version number must be raised by hand.
- **Godot** checks the same things, but keeps a settings file next to every asset and names results by path: [editor_file_system.cpp](https://github.com/godotengine/godot/blob/1d0a6fe97e8e19781f4915dafa6f745f795ce73e/editor/file_system/editor_file_system.cpp) [C]. Many small files, and renaming means importing again [I].
- Godot and O3DE both mark a failed import so that it is not repeated forever: [assetProcessorManager.cpp](https://github.com/o3de/o3de/blob/0d92ef7779ab6fbe6c5346636ed92a4ede04d77d/Code/Tools/AssetProcessor/native/AssetManager/assetProcessorManager.cpp) [C].
- **First version:** `cache/<hash>`, where the hash covers the source bytes, the bytes of files it refers to, the settings and the importer program itself. Settings come from names and folders (`*_normal.png`). Several agents can then share one cache: write to a temporary name, then rename.

## 10. Running without a window
- **Godot** has `--headless`, `--quit-after`, `--fixed-fps` and `--check-only`: [main.cpp](https://github.com/godotengine/godot/blob/1d0a6fe97e8e19781f4915dafa6f745f795ce73e/main/main.cpp). Its silent audio driver still mixes on a timer: [audio_driver_dummy.cpp](https://github.com/godotengine/godot/blob/1d0a6fe97e8e19781f4915dafa6f745f795ce73e/servers/audio/audio_driver_dummy.cpp). But its headless mode draws nothing ([display_server_headless.h](https://github.com/godotengine/godot/blob/1d0a6fe97e8e19781f4915dafa6f745f795ce73e/servers/display/display_server_headless.h)), so it cannot take pictures [C]. **Draw offscreen instead.**
- **s&box** runs several peers in one process on a simulated clock, with delay, jitter, loss and pauses: [SimTransport.cs](https://github.com/Facepunch/sbox-public/blob/071e72540f9dade595af4ebc5711b6739a8656e3/engine/Tests/Sandbox.Test.NetSim/Sim/SimTransport.cs), [NetSimulation.cs](https://github.com/Facepunch/sbox-public/blob/071e72540f9dade595af4ebc5711b6739a8656e3/engine/Tests/Sandbox.Test.NetSim/Sim/NetSimulation.cs). Its editor offers agents tools for status, log, pictures and timings: [tools.md](https://github.com/Facepunch/sbox-public/blob/071e72540f9dade595af4ebc5711b6739a8656e3/engine/Launcher/SboxCli/skills/sbox-cli/references/tools.md) [C].
- **First version:** `kengi check game --bots 64 --ticks 7200 --delay 100 --loss 2 --shots 3`. Simulated time, so it runs faster than real time. It prints one report: errors with file and line, crashes, `dropped`, worst and typical tick time, bytes per client and second, number and size of prediction corrections, and paths of the pictures. The exit code says pass or fail.

## 11. What argues against our decisions
- **Two processes.** I found no engine here that does this. They load game code into the engine's process [C for the reload code I read]. The nearest is Quake III: its game code runs in a small virtual machine that can only reach its own block of memory ([vm.c](https://github.com/id-Software/Quake-III-Arena/blob/dbe4ddb10315479fc00086f08e25d968b4b43c49/code/qcommon/vm.c)) [C, ideas only]. So the wish is old and sound, but our way of doing it is untested by others. Costs to measure: two switches between programs per command, a 2 s freeze when the game hangs (`patience_ms`), and any later wish to use several threads.
- **Copying the whole world.** History, `before` and `others` hold 27 copies [K]. Good for 64 players. For a city, keep history only for what can be shot.
- **Events arrive after all updates** [K]. Two players can kill each other in the same tick. That is fair, but should be a decision.
- **Order within a tick.** A bot has no `seen`, so it reads players before it already moved and those after it not yet [K]. Reading the previous tick for everybody would remove this and later allow threads [I].

## 12. Licences

Read from each project's licence file at the linked commit. This is not legal advice.

| Project | Licence | May code be reused? |
|---|---|---|
| s&box | MIT: [LICENSE.md](https://github.com/Facepunch/sbox-public/blob/071e72540f9dade595af4ebc5711b6739a8656e3/LICENSE.md) | Yes, with the notice. **Not** the ready-made programs in `game/bin` (own terms). Its Source 2 core is not published as source |
| Stride | MIT: [LICENSE.md](https://github.com/stride3d/stride/blob/ab43b334a7fe8c10fc449cc364de8fe3ff2f0ead/LICENSE.md) | Yes, with the notice |
| Godot | MIT: [LICENSE.txt](https://github.com/godotengine/godot/blob/1d0a6fe97e8e19781f4915dafa6f745f795ce73e/LICENSE.txt) | Yes, with the notice. Bundled libraries have their own: [COPYRIGHT.txt](https://github.com/godotengine/godot/blob/1d0a6fe97e8e19781f4915dafa6f745f795ce73e/COPYRIGHT.txt) |
| O3DE | Apache-2.0 or MIT, our choice: [LICENSE.txt](https://github.com/o3de/o3de/blob/0d92ef7779ab6fbe6c5346636ed92a4ede04d77d/LICENSE.txt) | Yes. MIT is simpler. Bundled parts differ |
| Jolt, ozz, cr, Fyrox, netfox | MIT: [LICENSE](https://github.com/jrouwe/JoltPhysics/blob/f1b2b0a1291ab81529ebe2d1cb1e5783036a4475/LICENSE), [LICENSE.md](https://github.com/guillaumeblanc/ozz-animation/blob/744eb9d99f606eda849acb0b1204f7a3dc20bca1/LICENSE.md), [LICENSE](https://github.com/fungos/cr/blob/1c3f8302320dee8206cf85d6aeb9e9a9cd78b527/LICENSE), [LICENSE.md](https://github.com/FyroxEngine/Fyrox/blob/042fed91f5a6a75ba112f97890c633df20581576/LICENSE.md), [LICENSE](https://github.com/foxssake/netfox/blob/339830e360bb7bda1c5ff4641471f2b91bc690b0/LICENSE) | Yes, with the notice |
| Clay | zlib: [LICENSE.md](https://github.com/nicbarker/clay/blob/e6cc36941ab2af5d81107617039d6f527a1c660b/LICENSE.md) | Yes. Mark changes, keep the notice in the source |
| yojimbo | BSD, 3 clauses: [LICENCE](https://github.com/mas-bandwidth/yojimbo/blob/093c26e584452d14bfebd29780f02db89e5ea7e3/LICENCE) | Yes. The notice also goes with finished programs, no advertising with their names |
| miniaudio | Public domain or MIT without attribution: [LICENSE](https://github.com/mackron/miniaudio/blob/877ea4a7c2601c7b0f2a44e83dfac42e6470fea6/LICENSE) | Yes, no conditions |
| Quake III | GPL-2: [COPYING.txt](https://github.com/id-Software/Quake-III-Arena/blob/dbe4ddb10315479fc00086f08e25d968b4b43c49/COPYING.txt) | **No. Ideas only.** |
| OpenMoHAA | GPL-2.0 according to `GOAL.md`, not checked here | **No.** Compare behaviour only |

## 13. Not verified
- Nothing was built, run or measured. Sizes and times marked [I] are arithmetic.
- s&box's animation and physics cores are closed, so only the code around them was read.
- "Not found" means a text search in the files I fetched, not proof of absence.
- `engine/script/compile.ts` did not yet implement `DESIGN.md` 0.2, so the kengi findings come from the engine side alone.
