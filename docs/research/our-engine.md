# Does our engine know too much?

Read in our own code on 2026-12-25, at `abfe83d`. What other engines do is in `engine-boundaries.md` and `renderer-features.md`. The
shaders are looked at in `shaders-by-feature.md`.

**Yes.** No game is named in the engine, and that rule holds. But one kind of game is built into its middle: people who walk through a world
of blocks or a map file. Three optional things, `blocks`, `characters` and the map file, are known by nearly every package.

## What is known where

| Thing | Known by, although it is not their work |
|---|---|
| World of blocks | `bridge` (`grid`, `kinds`, `changes`, `cells`), `network` (a packet of its own), `host` (`undoBlocks`), `physics` (`cells`), `runtime` (`buildBlocks`, `putBlock`), `renderer` (`land`), the light, the language (`blocks`, `layer`) |
| People | `bridge` (`DrawBody`, `max_bodies`, `model_count`), `runtime` (`character`, `characterHolds`), `renderer` (`people`), `app` (`--characters`, `--pose`), the language (`draw_character`) |
| Map file | `bridge` (`solids`, `planes`, `places`), `host`, `physics` (`map`), `renderer` (`map`), the light |
| Kinds of surface | `Surface` in `shaders/layout.zig`: `crate`, `barrel`, `door`, `fence` are things in a level, not facts about light |

## What it costs
- **Not memory.** `Shared` has a place of 10 MiB for blocks in every game, but the system only gives memory that is touched. Measured in
  `games/shooter`: about 26 MiB of places for each program, and 488 KiB in use over all three together.
- **Work for many at once.** A new feature today touches `layout.zig`, `renderer.zig`, `pipelines.zig`, `bridge.zig`, `context.zig` and
  the compiler. Two people who add two features meet in all of them.
- **Closed doors.** The light chooses from `enum { boxes, map, blocks }`. A fourth kind of world means changing the light itself.
- **Light that is wrong.** Lamps ask only blocks what stands in the way, so on a map file they shine through walls
  (`light.slang:282`). The look of the sky, the film curve and the guessed light also depend on whether there are blocks.
- **One world at a time.** A map file switches the boxes of the scene off, in `physics` and in `writeLevel`.

## What is already right
- The packages and what each may use are written down in `build.zig`, and Zig refuses the rest.
- Entities, events, snapshots, prediction and replacing a running game know nothing about people or blocks.
- `characters` and `vrm` are apart: one moves people, the other only reads a file.
- Input knows keys and buttons, and never what they mean.

## Three kinds of things
The question is not whether a thing may be in this repository, but whether anything in the middle knows its name.

1. **Core:** every game needs it, whatever it looks like. Memory, time, input, entities, network, one picture with light and shadows.
2. **Piece:** many games want it, and none must have it. People, a world of blocks, a map file, a sky. A piece is one folder with all of
   its code, its shaders, and its words for games. It uses the core, and the core never names it.
3. **Game:** a choice of taste. What a crate looks like, how fast one runs, which keys do what.
