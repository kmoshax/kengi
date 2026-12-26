# One folder for each piece: shaders and drawing

Built and measured on 2026-12-25, beginning at `abfe83d`. The numbers were measured on our own two games while the work went on, most of
them before the games were written in kaflang. GPUs: RTX 4050 Laptop ("RTX") and the Intel graphics in the same computer ("Intel").

## The answer in short
**It was not right that all shaders stood on one level.** Four kinds of files lay side by side: the core, optional pieces, things a game
chooses, and a program that only runs while building. Now each piece is one folder in `engine/pieces/`, there is one list of them in
`build.zig`, and the renderer names none.

- A game no longer pays for pieces that it does not use. A lake in `waha` got cheaper when it stopped carrying the code of maps.
- After an edit to the shaders of one piece the picture stands still for 0.1 to 0.7 s. It was 2.8 to 3.0 s.
- Lamps used to shine through the walls of a map. Now they stop at them, on both GPUs.

## Where one thing knew another
Files and lines at `abfe83d`, before the work began.

| Who | Knew | Where |
|---|---|---|
| Frame, for every shader | blocks | `layout.zig` 170-173, 181, 184 |
| | the map | `layout.zig` 160-164 |
| Push, for every draw | people | `layout.zig` 194-201 |
| Light | rays through blocks and the map | `light.slang` 45-198 |
| | marks that say what was hit | `light.slang` 13-26, 261, 270 |
| | "are there blocks" as a question of light | `light.slang` 282-288, 392-426 |
| Sky | "are there blocks" as the colour of the ground | `sky.slang` 31, 116 |
| Film and air | "are there blocks" as a kind of look | `finish.slang` 235, 255, 269 |
| Blocks | surfaces that stood in the file of the map | `map.slang` 28-225 |
| Renderer | blocks, map and people by name, in every step | `renderer.zig`, 17 places |
| Light on the CPU | a closed list: boxes, map, blocks | `light.zig` 14, 49-62 |

The worst of it was not the rays. It was that "there are blocks" meant "this is how the world looks", in the sky, the film and the light.

## Ways to cut, and what they cost

| Way | GPU time | Time after an edit | Simple? | Verdict |
|---|---|---|---|---|
| Everything in one program, chosen by `if` while drawing | pays for all pieces: lake +1.35 ms | 1 s, then 2.8 s of standing still | yes | was |
| **One list in the build, and constants set while a pipeline is made** | the same as leaving the code out | only the files that import it | yes: one shader build for all games | **taken** |
| Another shader build for each game | the same | the same | no: a build for each game, in another folder | not needed |
| Slang interfaces and modules that are linked later | not measured. Should be the same | not measured | no: a second system next to Zig's | not needed |
| One acceleration structure of the GPU for everything | not measured | - | Intel here cannot do it, so we would keep both | not now |
| A pass of its own for the rays of each piece | not measured. Rays would have to be written to memory between passes | - | no | not now |

How sure is the second line? `games/shooter`, light, four runs each: blocks asked while drawing 2.12 to 2.32 ms. Switched off by the
constant 2.07 to 2.16. Left out of the source 2.06 to 2.17. The driver really removes the code.

## How it is now
```
engine/
  build.zig              const pieces = .{ .map, .people, .blocks };      the only list
  shaders/               the core: frame, ray and hit, light, sights, sky, surfaces, noise, finish
  drawing/               what the renderer and the pieces share. drawing.zig is the contract
  renderer/              one picture. It walks the list
  tools/shaders.zig      writes Slang from every layout.zig, and `traceWorld` from the list
  pieces/<piece>/
    <piece>.zig          for anybody: its types, and `Share`, what a game says about it
    layout.zig           what its shaders read
    rays.slang           trace<Piece>(ray, hit)
    drawing.slang        how it looks
    drawing.zig          `Piece`: isUsed, refresh, prepare, compute, draw, free
```
- **Data of a piece** is at `frame.pieces[<piece>_place]`. Only its own shaders know what is there, so nobody else meets in `layout.zig`.
- **A ray** says what it needs: the nearest thing, anything at all, or only what can change. **A hit** says how far, which way, and what colour.
  Whoever finds something nearer writes the whole hit.
- **The look is numbers** in the frame: the ground, guessed light, shade in corners, murk. The game or a piece sets them. Nobody asks what the
  world is made of.
- **A missing answer does not compile.** Even people say in their `layout.zig` that they stop no rays. Whoever stops none has no
  `rays.slang`, and the pipelines need not be made again when they come.

## What it costs and brings
**Speed.** Before is `240f91a`, which had blocks as a piece already. After is the same with the lamps that remember, the map and the people.
Average in ms on the GPU, 10 bots, `--clock 60`, two runs of each in turns. For each number the lower run is shown, because other programs
were running at times. RTX draws 1920x1080, Intel 960x540.

| View | `--eye` | RTX `light` | RTX `world` | Intel `world` |
|---|---|---|---|---|
| `shooter`, yard | 0,2,14,0,0 | 2.54 → 2.06 | 4.01 → 3.09 | 7.53 → 7.80 |
| `shooter`, hall | 9,1.7,-15.2,1.4,0 | 2.50 → 2.04 | 4.86 → 2.65 | 7.14 → 7.62 |
| `shooter`, track | 0,2,6,0,0 | 2.54 → 2.05 | 4.10 → 2.67 | 6.17 → 6.31 |
| `shooter`, from above | 10,8,30,0.4,-0.2 | 2.54 → 2.07 | 3.91 → 3.26 | 6.17 → 6.27 |
| `waha`, wide | 0,30,60,0,-0.3 | 3.17 → 3.13 | 4.35 → 4.40 | 15.04 → 14.47 |
| `waha`, lake | 5,15,22,0.3,-0.35 | 3.23 → 3.19 | 11.67 → 10.32 | 20.79 → 19.21 |
| `waha`, dry land | 30,30,8,-0.9,-0.25 | 3.26 → 3.22 | 3.51 → 3.48 | 12.23 → 11.75 |
| `waha`, lamps | 44,25,-20,0,0 | 3.25 → 3.20 | 3.60 → 3.54 | 11.56 → 11.24 |
| `waha`, under water | 5,9,10,2.6,0.1 | 3.27 → 3.22 | 2.98 → 2.94 | 9.77 → 9.02 |
| `waha`, from far | 0,60,100,0,-0.4 | 3.06 → 3.01 | 5.15 → 5.04 | 23.00 → 21.91 |
| `waha`, night | 44,25,-20,0,0 and `--clock 295` | 3.26 → 3.22 | 3.70 → 3.63 | 11.93 → 11.74 |

- RTX is quicker everywhere, except `world` in the wide view of `waha`, which is 0.05 ms slower.
- On Intel `world` is 2 to 8 % quicker in `waha`, and 2 to 7 % slower in `shooter`. Its lamps stop at walls now. Before, they shone through.
- `light` on Intel is left out. It jumps too much to compare.

**Pictures.** How far two pictures of the same view are apart (RMSE, on RTX, without bots). Two runs of the same code differ too, from film
grain and moving water. Each pair was compared once.

| View | Same code twice | Before and after |
|---|---|---|
| `shooter`, yard | 0.23 % | 0.30 % |
| `shooter`, hall | 0.23 % | **0.84 %** |
| `shooter`, track | 0.23 % | 0.24 % |
| `shooter`, from above | 0.23 % | 0.23 % |
| `waha`, wide | 0.22 % | 0.24 % |
| `waha`, lake | 0.45 % | 0.47 % |
| `waha`, dry land | 0.26 % | 0.27 % |
| `waha`, lamps | 0.33 % | 0.28 % |
| `waha`, under water | 0.24 % | 0.24 % |
| `waha`, from far | 0.28 % | 0.26 % |
| `waha`, night | 0.23 % | 0.23 % |

The hall changed on purpose: the edges of lamp shadows are softer. The yard changed a little. In the other nine views no change can be told
from what the same code does twice.

One view from the very beginning (`cda7c02`, sun stopped, RTX): lake `world` 10.79 before everything, 11.79 with one trace for all light, 10.43 now.

**People as a piece bring no speed**, and cost none: lake `world` 10.43 and 10.45. What they bring is order. The renderer lost its last names,
and a match without characters makes no pipelines for them.

**After an edit** (RTX, playing `waha` with `--live`, a real change saved, driver cache empty for it):

| Changed | Compiled after | On screen after | Picture stood still |
|---|---|---|---|
| `finish.slang` | 0.23 s | 0.34 s | 0.10 s |
| drawing of people | 0.37 s | 0.78 s | 0.38 s |
| drawing of blocks | 0.59 s | 1.26 s | 0.65 s |
| `light.slang`, which five files import | 0.30 to 0.70 s | 1.83 s | five times, 0.02 to 0.71 s |

## Lamps, the one real cost on the way
Asking the whole map for each lamp and each pixel was right, and too slow: `world` in the hall of `shooter` went from 2.50 to 4.87 ms. It was
the rays, not the code: with the code there and no ray sent it was 2.67.

But neither the lamps of a map nor its walls ever move. So each lamp looks around once, before the first picture, in 128 x 128 directions, and
remembers how far it sees. A pixel read four of these numbers. That is 2.65 ms, the light of the probes gets cheaper too, and a weak GPU has
right lamps for the first time. Against exact rays the picture of the hall differs by 0.68 %. Without any walls for lamps it was 3.36 %.

- **Teeth, found on real maps.** Where a shadow ended far from its lamp, one direction was a patch of 20 cm on the wall, and the edge became a
  saw. Now a patch says one of two things. Either there is one flat wall, and how it leans: then every point is known exactly. Or there are
  several, and how near the first and the last are: only what is between them needs a ray. In rooms that is every fifth to every second
  pixel. A lamp whose light is less than 5 % of what is there anyway gets no ray.
- It takes 64 KiB for each lamp. The map with the most lamps has 868 of them, which are 54 MiB.
- A ray to a lamp has to end at the lamp. It began 2 cm in front of the wall and kept its direction, so it passed the lamp by 2 cm, and
  whatever stood close to the lamp threw its shadow 20 cm beside the right place.
- Lamps between blocks still send rays, because blocks change. Those rays are quick.

## Two things learned about shaders
- Reading `frame.pieces[place]` again at every step of a ray cost Intel 1.0 ms of light in `waha`. Read once for each ray it costs nothing.
- slangc 2026.18.2 crashes when a loop with two ways out stands in a file with `discard`. One way out works, and reads better.

## Compared with `renderer-features.md`
Agreed, and done: one list joined while building, the look as data, one trace for all light. Different in two places:
- **No `surfaceAt(hit)`.** A hit carries its colour. Light needs nothing else today. Once it needs more, such as glow or gloss, the hit
  gets one more field.
- **No shaders for each game.** The constants do the same without a second build.

## What is still not cut
| What | Why it stays, or what is missing |
|---|---|
| Boxes | The core uses them for panels of a level without a map, for everything a game draws by hand, and as stand-ins for moving things in the light. Moving them needs one more question: which boxes may a ray ask. No game wants to do without them |
| Sky | Nobody has a second one yet |
| `solids`, `planes`, `places` in the bridge | They are not drawn. `library/engine` reads them to walk and to begin. They would leave together with a `library/map` |
| `crate`, `door`, `barrel`, `fence` in `Surface` | Patterns from the game are their own step in `STRUCTURE.md` |
| `app` | Gives the map its file and the people their models, by name, and lines people up for `--pose`. It has to come from somewhere |
| The level number of a grid | The map says 1 and blocks say 2, by agreement. Two pieces with the same number would share their light |

## Not measured, not proved
- One acceleration structure, passes of their own, linked Slang modules: judged by thinking.
- Intel shares its power with the processor, and other programs were compiling. Its `light` and `finish` jump by a factor of two between runs of the
  same code. Only `world` and `shadows` are steady enough to compare.
- Maps with hundreds of lamps.
- How long an edit takes to show up on Intel, and on the newest main.
- Windows, AMD, and a world that has a map and blocks at once.
- That a piece can be deleted was tried in a copy, with blocks only. `app` and `vrm` name people, and `app` names the map.
