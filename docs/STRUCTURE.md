# How the engine is divided

Decided on 2026-12-25 after reading other engines (`research/`) and our own. What is done stands at the end.

## Three kinds of things
| Kind | What it is | Who may name it |
|---|---|---|
| **Core** | what every game needs, whatever it looks like | everybody |
| **Piece** | what many games want and none must have: people, blocks, a map file, a sky | games, and the one list of pieces |
| **Game** | a matter of taste: speeds, colours, what a crate looks like | nobody else |

**The core never names a piece.** It asks questions, and whoever has an answer gives it.

| The core asks | Where | Who answers today |
|---|---|---|
| What is near this moving box? | `physics` | boxes, map shapes, blocks |
| How far away does this ray hit you? | `physics`, and the light on the GPU | the same three |
| What do you draw at this moment: shadow, solid, line, clear? | `renderer` | boxes, map, blocks, people |
| What is your surface where the ray hit? | the light on the GPU | boxes, map, blocks |

A piece never computes light. It gives a surface, and the core lights it, so everything in a picture fits together.

## Folders
```
engine/
  math/  input/  images/  physics/          know nothing of the engine
  bridge/  host/  network/                  the match: memory, programs, players
  library/                                  what games import: entities, input, drawing, people, blocks
  vulkan/  renderer/                        one picture
  shaders/                                  the core's own: frame, light, noise, finishing the picture
  pieces/
    boxes/  blocks/  level/  people/  sky/  one folder each: its code, its GPU structs and its shaders
  app/  tools/                              the program, and what runs only while building
```
Each piece has up to three parts, because two programs run: what lies in the shared memory, what the engine draws, and what the game can
call. A change to how blocks look must not compile the game again.

## Rules
1. **A piece can be deleted.** Its folder and its lines in the list go, and everything else still compiles.
2. **One list, joined while compiling.** No registration at run time, no names in text. A missing answer does not compile.
3. **The look belongs to the game.** "Are there blocks?" never decides the colour of the sky.
4. **A question that fits only one piece is the wrong question.**

## What we do differently from others, and why
- **Not everything becomes triangles**, as in Wicked and many others. A ray walks through blocks faster than through any tree.
- **No plugins at run time**, as in O3DE, Stride and Defold. They serve strangers and editors. We have neither.
- **No ready-made player**, as in Unreal and s&box, whose users fight with it. The core slides a box, and the game writes how one walks.
- **The network knows no feature.** Big worlds are bytes with a list of changes, so a second kind of world costs no line of network code.

## Order of work
- [x] Network and host know a `Ledger` of bytes instead of blocks.
- [x] `physics` asks. It uses nothing but `math`. 60 000 random moves and as many rays, on a map and in blocks, end exactly as before.
- [ ] Shaders and drawing: one folder for each piece, `trace` and `surfaceAt` from the list. A prototype is being measured.
- [x] The look as data that the game chooses.
- [x] Lamps stop at every wall, not only at blocks.
- [x] Games are written in kaflang. A library for each piece, joined while compiling. The old language is gone.
- [ ] The memory of pieces out of `bridge`.
- [ ] Surface patterns from the game: `crate`, `door`, `barrel` and `fence` leave the engine.
