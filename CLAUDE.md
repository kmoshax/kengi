# kengi

A game engine with no editor. Read `GOAL.md` for what we are building, and `lang/SPEC.md` before writing game code.

| Folder | What |
|---|---|
| `games/shooter/` | the shooter, in our own language (`.game` files), and its map as code (`station.ts`) |
| `games/waha/` | a small game about a world of blocks, to try the engine on |
| `engine/` | the engine, in Zig 0.17.1. Its folders are below |
| `lang/` | the compiler from `.game` to Zig, written in TypeScript and run with bun |
| `kaflang/` | the compiler of kaflang, which will take the place of `lang/`. Its design is in `docs/language/` |
| `gen/` | what was made from `games/`: Zig from the compiler, and maps. Never edit it |
| `convert/` | makes `.kengi` files, the only format the engine reads: `map.ts` from levels, `vrm.ts` from characters, `shapes.ts` from code |
| `local/` | files that stay on this machine and never go anywhere else: converted levels and characters |
| `docs/` | what we learned from other engines, the list of features to cover, and `language/`, the design of kaflang |

## Running
- `./kengi play --bots 10` plays the shooter, `./kengi play --game waha` the block game. Saved game code and shaders appear in the
  running match. A file with a mistake is used as it was before, so it does not hold up anyone else.
- `./kengi check --bots 30 --delay 100 --loss 2 --picture /tmp/a.png` plays by itself with no window and reports problems.
  `--eye x,y,z,yaw,pitch` takes the picture from a fixed place. Run it after every change, and look at the picture after a
  change to what is drawn. Use another `--port` when several run at once. `--clock 290` looks at night in `waha`.
- `bun convert/vrm.ts <in.vrm> <out.kengi>` converts a character, VRM 0.x or 1.0. Those in `local/characters/` are loaded by themselves.
- `bun lang/testing/run.ts` checks the language. `zig build kaf && zig-out/bin/kaf self` checks kaflang.

## How it fits together
Two programs run: the engine, and the game, which shares memory with it and is replaced when its code changes. Each folder in
`engine/` is a module of its own. `build.zig` says which others it may use, and Zig refuses anything else.

| `engine/` | Uses | What |
|---|---|---|
| `shared/` | nothing | what both programs know: the shared memory, maths, blocks, `.kengi` files, and what the GPU reads |
| `game/` | `shared` | runs inside the game program |
| `net/` | `shared` | the server, the clients, and starting the game program |
| `draw/` | `shared` | everything that is drawn, with its shaders |
| `app/` | all but `game` | the engine program: options, the window, `kengi check` |

- **Numbers and shapes are written once.** `shared/gpu.zig` has every struct and surface that the shaders use. `draw/slang.zig` turns it
  into Slang while building, and `convert/layout.ts` reads it, `shared/pack.zig` and the limits for the converters and the compiler.
- `game/play.zig` calls each entity and delivers events. `snapshot.zig` turns the world into messages, and `layout.zig` moves values to
  the new layout by name and type when fields change while playing. `kit.zig` is what game code may call.
- `net/host.zig` starts the game program and replaces it. After a crash the world goes back to before the crash and the last version
  that worked takes over.
- `net/server.zig` decides, `net/client.zig` predicts its own player and draws others 6 ticks in the past. When a player acts, reading
  other entities shows them as that player saw them.
- `draw/renderer.zig` draws one picture. `record` in it is the order. `map.zig`, `land.zig` (blocks) and `people.zig` are what there is
  to draw, `body.zig` moves characters: walking, aiming, faces, hair and cloth. `view.zig` is the eye and the light, `pipelines.zig` which
  shaders run and how, `vk.zig` the thin layer over Vulkan.
- `draw/shaders/all.slang` includes the other shader files, one for each thing that is drawn.

## Rules
- TypeScript is formatted by prettier with a width of 140 and no parentheses around a single argument, Zig by `zig fmt`.
- No unit tests. Make mistakes impossible to compile, or have `./kengi check` catch them.
- A new built-in needs three things: `engine/game/kit.zig` or `engine/game/play.zig`, `lang/`, and a line in `lang/SPEC.md`.
- A number or a struct that two places need goes into `engine/shared/`, once.
- Files from the original game never enter this folder.
- Keep it small: no feature before the game needs it.
