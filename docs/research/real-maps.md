# Real maps: what made them slow, and how they open at once

Read and measured on 2026-12-26. **[W]** read whole, **[P]** read in part, **[S]** second hand, from somebody who describes it, **[M]** from
memory, not opened. Times of others are on their cards. Ours are from an RTX 4050 Laptop at 1920x1080, from ten places in each of 23 maps.

## The answer in short

- **It was not the rays.** Light on real maps was dear because the probes stood 4 m apart. In a room all eight around a wall were behind it, so
  each pixel read 64 more, and found little.
- **Rays of the hardware would not pay now.** The rule was: at least half of `light` on Anzio. All of `light` takes 0.4 ms there, so there is
  nothing left to halve.
- **The review's 20.7 ms were half a clock.** Its commit takes 10.3 ms here on the same map. When `finish` takes 2 ms and not 1.07, the card
  runs slowly to save power, and no time of that run can be compared with another.
- **All 23 maps take 6.9 ms on average, each in its own weather**, the slowest 8.9 ms, and the dearest of 230 places 13.6 ms. Dry they were
  6.3, 8.2 and 12.5 ms; before this work 8.5, 11.1 and 13.0.
- **A map that was never opened stands after 3 to 4 s**, because nothing has to be perfect in the first second. It gets finer while one plays.
  That is `--release` on a quiet computer: Anzio 3.0 s and Berlin 3.9, where it was 9.4 and 7.7. Beside fifteen busy programs Anzio takes 4.0 s,
  and 4.5 in the usual build. When the disk has no time either, even a map that is kept takes 10 s.

## Bounced light in rooms

| Method | Who | Gives | Costs | Take it? |
|---|---|---|---|---|
| Six grids of 16x16x16 probes, 64, 32 and 16 rays each | [id Tech 8, Sousa 2025](https://www.advances.realtimerendering.com/s2025/content/SOUSA_SIGGRAPH_2025_Final.pdf) [W] | fine near the eye, coarse far away | 2.05 ms with everything on a PS5 | the idea: what is near the eye is measured more often. Not the grids: a map ends, so one fine grid holds all of it |
| Probes on the screen, and light stored by place | [GI-1.0, Boissé and others 2022](https://gpuopen.com/download/GPUOpen2022_GI1_0.pdf) [P: method, table of times] | light nearly as fine as pixels | 1.9 to 3.4 ms on an RTX 3080, of which rays are only 0.1 to 0.3 | no: storing and calming the noise cost ten times the rays, and more than all of our bounced light |
| **One grid twice as fine in each direction, and coarser probes for those in walls** | ours | a room has probes of its own; a pixel reads 8, and more only where those are in walls | `light` 0.4 ms, 25 MB at most | **done** |

A probe knows how far the walls are along six axes, and five rays to each side tell a wall from a pipe or a rail. DDGI stores and filters a
small picture of distances for each probe instead.

One ray is one thread now. Before, one thread walked all 54 rays of a probe, and the whole card waited for the longest.

## Lamps and their shadows

| Method | Who | Gives | Costs | Take it? |
|---|---|---|---|---|
| Lamps sorted into cells | [id Tech 7](https://advances.realtimerendering.com/s2020/RenderingDoomEternal.pdf) [S]; id Tech 8 [W]: cells of the world, at most 64 lamps in each | a pixel asks only its own lamps | id: about 0.2 ms | we have it, in cells of the world |
| A picture of distances around each lamp | the usual way [M] | quick | teeth at the edges, and a distance that has to be guessed right | was ours, until the teeth were seen in red light |
| For each direction, a list of what could be in the way | [Haines and Greenberg 1986](https://doi.org/10.1109/mcg.1986.276832) [S] | exact | a list has no fixed size | the thought behind ours |
| **For each direction, the flat wall that is there** | ours, `sights.slang` | exact edges out of 32 bits: how near the wall is, and how it slopes. On an octahedron the nearness of a flat wall changes evenly, so nothing is guessed | each lamp looks around once, when the map comes | **done**. Only where several walls meet in one direction does a ray decide |

At the worst places those rays still cost 3 to 4 ms of `lit`. **There hardware rays could help**, and not in `light`: they are short, and pixels
side by side ask in nearly the same direction. Our tree has to stay for cards without them, so it would mean two ways that must agree.

## The first opening

| Method | Who | Gives | Costs | Take it? |
|---|---|---|---|---|
| Parts of pipelines, linked quickly and made better later | [Khronos](https://www.khronos.org/blog/reducing-draw-time-hitching-with-vk-ext-graphics-pipeline-library) [P] | no pause when a new state is met | more code | no: it helps against thousands of states. We have 54 pipelines, and our time goes into a few large shaders, which linking does not shorten |
| Asking the driver to optimise less | `VK_PIPELINE_CREATE_DISABLE_OPTIMIZATION_BIT` | nothing: NVIDIA's driver takes as long, and the result is as fast | - | tried, no |
| Asking the driver not to inline | [LunarG](https://www.lunarg.com/gfxreconstruct-startup-time-improved-by-10x/) [P]: 205 s became 32 s with NVIDIA | very quick | slower pictures [M] | not tried. A first set that is thrown away after some seconds could be made so |
| **Giving the driver only what a pipeline calls** | ours, `drawing/spirv.zig` | the driver works 42 s and not 77, added up over all cores | 180 lines | **done**: it reads the whole file again for each pipeline that is made from it |
| **Making a pipeline again only if it reads what changed** | ours | 31 s and not 42 | 30 lines | **done** |
| JPEG at an eighth of its size | [libjpeg](https://www.jpegclub.org/djpeg/) [S]; [Firefox](https://bugzilla.mozilla.org/show_bug.cgi?id=2033250) [P]: 2.4 times as fast | the mean of each square of 8x8 lies ready in the file | all codes must still be stepped over | **done**, 3 to 4 times as fast: a table steps over several codes at once |
| **Reading beside the pictures, 16 files at once** | the usual way [M] | 1 to 1.7 s less, more when the disk is busy | - | **done** |
| Coarse pictures first, fine ones later | the usual way to stream [M] | something to see at once | one can see how it gets finer | **done** for materials that were never made: 1.5 s, where all of them at once took 5 |

Rough materials are the true pictures at an eighth, no stand-ins. A few metres away nobody sees a difference; close to a wall one does, for some
seconds. Finished ones are the same to the last bit as if they had been made at once. `check` waits for them, so its pictures do not depend on
how quick a computer is.

## Where we are worse than the best, plainly

1. **Nothing finer than the probes bounces.** id and Lumen send rays from the screen. Under a table there is only the guess of corner shade.
2. **Mirrors know only the probes.** Wet stone stays flat.
3. **The very first start on a computer takes 8 s** until the world is there, because the driver has 31 s of work with all pipelines.
4. **One place is dearer than before.** Where many lamps meet in `obj_team2`, `lit` takes 9.3 of 13.6 ms, for the rays at the edges of their
   shadows.
5. **Bounced light is unsettled for a second after the eye jumps.** Each probe had only two turns then, so one ray that hits a wall beside a red
   lamp could colour the ground: seen once in twelve times, 70 % too red. Now each has four turns within 0.4 s. From one start to the next the
   light differs by 3.6 % and not by 7.5, and by 3 % once it is settled.

## So the plan

1. A ray for each second pixel, for small shade and mirrors. That is where hardware rays begin to pay.
2. Then the same rays for the edges of lamps.
3. What was cut of a map could be kept in a file: 1.3 s of every later opening.
