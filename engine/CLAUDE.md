# The engine

Every folder is a package. `build.zig` lists them all with the packages each may use, and Zig refuses anything else.

| Package | What |
|---|---|
| `math` | vectors, rotations, noise |
| `input` | what a player presses. What each key means is the game's own affair |
| `shaders` | all Slang shaders, and `layout.zig`: every struct and number that the GPU reads, written once |
| `images` | reads and writes PNG, and packs pictures for the GPU |
| `watch` | collects what looks wrong while a match goes on |
| `scene` | `.kengi` files. `authoring/` writes them from levels made as TypeScript |
| `physics` | moves boxes and sends rays through a world. It asks each part of the world two questions, `near` and `distance`, and knows none of them |
| `pieces/blocks` | a world of blocks, and how it is drawn |
| `characters` | people: their skeleton, faces, hair and clothes, and how they move |
| `vrm` | reads people from `.vrm` files, version 0.x and 1.0 |
| `vulkan` | a thin layer over Vulkan, and the window |
| `renderer` | one picture, from what the bridge holds. `record` in `renderer.zig` is the order |
| `bridge` | the memory that the engine and the game program share. Large data that changes a little at a time is in its `Ledger` |
| `host` | starts the game program, replaces it when its code changes, and goes back after a crash |
| `network` | the server decides, the client predicts its own player and draws others 6 ticks in the past |
| `app` | the program: options, the window, `check` |

Two programs run: the engine, and the game. They share the memory in `bridge`, so the game can be replaced while the match goes on.

`library/` is what games written in kaflang can import: `engine`, `people` and `blocks`. Each has `.kf` files, which say what there is,
and a Zig file for what is `native`. `library/engine/native/match.zig` is where a game program begins, and `written.zig` makes the bytes
that go to other computers and to the next program.

## Working on it
- `engine/kengi play|serve|join|check|build <game folder>` compiles what changed and runs it. While playing, saved code and shaders
  appear by themselves. A file with a mistake is used as it was before, so it holds up nobody else.
- Run `engine/kengi check games/shooter games/waha games/course` after every change, with `--bots 20 --delay 100 --loss 2`.
  After a change to drawing look at the picture. `--eye x,y,z,yaw,pitch` takes it from a fixed place, `--clock 290` at night in `waha`.
- `check` looks at every body in every picture: feet that slide or sink, knees, hands in walls, sudden jumps. For each kind of fault it says
  how often, how bad, when and where, and puts a photograph of the worst moment, with the bones drawn over it, into `.made/problems/`.
  What a piece should look like is measured by the piece itself: see `pieces/people/examine.zig` and `watch/`.
- `--film 9x0.06 --picture a.png` puts nine pictures, 0.06 seconds apart, on one sheet. Use it for everything that moves.
- The game's Zig file is `.made/game.zig`. Read it when Zig has something to say about a library.
- `tools/shaders.zig` turns `layout.zig` into Slang while building, and `scene/authoring/layout.ts` reads the same file.
