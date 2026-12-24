# kengi

A game engine with no editor. Read `GOAL.md` for what we are building, and `lang/SPEC.md` before writing game code.

| Folder | What |
|---|---|
| `game/` | the shooter, in our own language (`.game` files) |
| `waha/` | a small game about a world of blocks, to try the engine on |
| `lang/` | the compiler from `.game` to Zig, written in TypeScript and run with bun |
| `gen/` | what the compiler wrote. Never edit it |
| `engine/` | the engine, in Zig 0.17.1 |
| `shaders/` | shaders, in Slang |
| `maps/` | maps written as code. `./kengi` makes `maps/station.kengi` from `maps/station.ts` when it is needed |
| `tools/` | make `.kengi` files, the only format the engine reads: `map.ts` from levels, `vrm.ts` from characters |
| `local/` | files that stay on this machine and never go anywhere else: converted levels and characters |
| `docs/` | what we learned from other engines, and the list of features to cover |

## Running
- `./kengi play --bots 10` plays the shooter, `./kengi play --game waha` the block game. Saved game code and shaders appear in the
  running match. A file with a mistake is used as it was before, so it does not hold up anyone else.
- `./kengi check --bots 30 --delay 100 --loss 2 --picture /tmp/a.png` plays by itself with no window and reports problems.
  `--eye x,y,z,yaw,pitch` takes the picture from a fixed place. Run it after every change, and look at the picture after a
  change to what is drawn. Use another `--port` when several run at once. `--clock 290` looks at night in `waha`.
- `bun tools/vrm.ts <in.vrm> <out.kengi>` converts a character, VRM 0.x or 1.0. Those in `local/characters/` are loaded by themselves.
- `bun lang/testing/run.ts` checks the language.

## How it fits together
- `engine/main.zig` opens the window and plays, `engine/match.zig` holds the server and a player, and `engine/check.zig` is
  `kengi check`.
- `engine/host.zig` starts the game as a separate program that shares memory with the engine, and replaces it when the code
  changes. After a crash the world goes back to before the crash and the last version that worked takes over.
- `engine/play.zig` runs inside the game program: it calls each entity, delivers events, and turns the world into messages.
  When fields change while playing, values move to the new layout by name and type.
- `engine/kit.zig` is what game code may call, and the memory both programs share.
- `engine/net.zig`: the server decides, clients predict their own player, and others are drawn 6 ticks in the past. When a
  player acts, reading other entities shows them as that player saw them.
- `engine/body.zig` moves characters: walking, aiming, faces, hair and cloth. `engine/land.zig` turns blocks into faces.
- `engine/draw.zig` draws one picture. `record` in it is the order. `engine/view.zig` is what the shaders are told about the
  picture, `engine/pipelines.zig` which shaders run and how, `engine/vk.zig` the thin layer over Vulkan.
- `shaders/room.slang` includes the other shader files, one for each thing that is drawn. A new one also goes into `build.zig`.

## Rules
- TypeScript is formatted by prettier with a width of 140 and no parentheses around a single argument, Zig by `zig fmt`.
- No unit tests. Make mistakes impossible to compile, or have `./kengi check` catch them.
- A new built-in needs three things: `engine/kit.zig` or `engine/play.zig`, `lang/`, and a line in `lang/SPEC.md`.
- Files from the original game never enter this folder.
- Keep it small: no feature before the game needs it.
