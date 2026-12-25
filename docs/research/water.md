# Water: what the best do, and what we take

Read on 2026-12-25. **[W]** read whole, **[P]** read in part, **[S]** only a summary or the project's page, **[M]** from memory, because the paper
could not be opened. Times are those of the authors, on their cards. Ours are from an RTX 4050 Laptop at 1920x1080.

Three names in our code were never opened themselves, only read about: Tessendorf (his method stands in the talk on War Thunder), Eckart (his
speed of waves in shallow water, within 5 %, stands in [arXiv 1809.03221](https://ar5iv.labs.arxiv.org/html/1809.03221)) and Strugar (his patches stand in Mao and Wu).

One demand decides more than all others: **the server and every computer must give the same height for a place and a time**, without reading
anything back from a graphics card. Whatever has to be simulated step by step fails there, or has to run on every CPU too.

## The open sea

| Method | Who, when | Gives | Costs | Take it? |
|---|---|---|---|---|
| Spectrum with FFT, several squares of different size | Tessendorf 2001 [M]; [War Thunder, Tcheblokov 2015](https://developer.download.nvidia.com/assets/gameworks/downloads/regular/events/cgdc15/CGDC2015_ocean_simulation_en.pdf) [W] | thousands of waves, the usual way | 0.5 ms on a GTX 770, and a second FFT of 128x128 on every CPU, with 57 MB of old results for late players | no: 256 waves in 4 squares look good enough in our pictures, and the CPU answers for any time in the past without storing anything. One answer costs 0.9 µs (13 to 16 µs while a game is compiled for debugging, as `play` does) |
| Measured spectra, waves that spread less the longer they are, swell | [Horvath 2015](https://cdn.shopify.com/s/files/1/0134/1131/9867/files/EmpiricalDirectionalWaveSpectra_DigiPro2015_Jun20_2015_Optimized.pdf) [P] | seas that look right without trying | nothing at run time | yes, small: ours has the slope of Phillips and one spread for each group |
| Waves smaller than a pixel become roughness | Bruneton, Neyret, Holzschuch 2010 [S: [slides of a course](https://cgg.mff.cuni.cz/%7Ejaroslav/teaching/2012-npgr031/prezentace/Realtime%20Realistic%20Ocean%20Lighting.pdf)] | light stays right from near to far | a second moment in each pixel | we have it, **with a mistake, see below** |
| Whitecaps from how much waves squeeze the surface, averaged by mean and variance | [Dupuy, Bruneton 2012](https://liris.cnrs.fr/Documents/Liris-5812.pdf) [W] | the right share of white at any distance | two numbers in each pixel | we have the same idea. It has no foam that stays, which they name as their first gap |

## The shore

| Method | Who, when | Gives | Costs | Take it? |
|---|---|---|---|---|
| Distance to the shore as the phase of waves, a map of what the land shelters, wet sand | War Thunder 2015 [W] | waves parallel to every beach | little | ours is the next step of it: the *time* at which a wave arrives, so waves are slower in shallow water, turn into bays and around heads |
| One baked cross-section of a breaking wave, moved along fronts that artists draw | [Horizon Forbidden West, Malan 2022](https://advances.realtimerendering.com/s2022/SIGGRAPH2022-Advances-Water-Malan.pdf) [W] | waves that curl over, the best there is | very many triangles, their own complaint, and artists for every bay | later perhaps, with our fronts instead of drawn ones. A flat beach has waves that spill and do not curl |
| Shallow water on a grid | [Mao, Wu 2023](https://media.gdcvault.com/gdc2023/Slides/Open-World+Water+Rendering+and+Real-Time+Simulation_Mao_Zhenyu%26Wu_Kui.pdf) [P], [Crest 5](https://docs.crest.waveharmonic.com/Components/Inputs/ShallowWaterSimulation.html) [S] | floods, streams, water that runs around things | 0.13 ms on an RTX 3080 for a grid, foam included below 0.3 ms | no: cells of 1 m are coarser than our foam, they write that joining it to other waves did not work well, and a server would have to run it |
| Shallow water and waves of all lengths together | [Jeschke, Wojtan 2023](https://research.nvidia.com/labs/prl/shallow-water-simulation/files/Dispersive_Waves_in_SWE.pdf) [W] | the only one where the wake of a boat runs up a beach | about 10 ms for 512x512 on an RTX 2080 Max-Q | no: too slow, and stepwise. It is the one to come back to for floods |

## Wakes, and whatever moves in water

| Method | Who, when | Gives | Costs | Take it? |
|---|---|---|---|---|
| Wave particles | Yuksel, House, Keyser 2007 [S: [page](https://cemyuksel.com/research/waveparticles/)] | rings from hundreds of things, always stable | 170 pictures a second in 2007 | no: all of them run at one speed, so there is no true wake |
| Wave packets 2017, [surface wavelets 2018](https://visualcomputing.ist.ac.at/publications/2018/WSW/) | Jeschke, Wojtan and others [S] | true wakes, turned back by walls | not opened | no: a state that grows step by step |
| Simulation of waves on grids around the eye | [Crest](https://crest.readthedocs.io/en/4.23.0/user/waves.html) [S] | wakes for everything near the eye | 60 steps a second | no: a server has no eye |
| FFT far, wave particles near | [arXiv 2511.02852](https://arxiv.org/abs/2511.02852), 2025 [S] | both in one surface | 86 pictures a second on an RTX 4080 | no |
| Kelvin's wake for one straight course | [Colen, Kolomeisky 2020](https://arxiv.org/abs/1902.01884) [P] | why fast boats have narrow wakes: their size cuts off short waves | – | the physics of it, yes |
| **Sum of what every past push did** | ours, below | true wakes also in curves, and rings around whoever swims | see below | **yes** |

A thing that moves through water pushes it down again and again. What one round push does to still, deep water is known exactly, as an
integral (linear waves, equation 8 of Colen and Kolomeisky). It depends only on the distance and the age, both measured by the size of the
push, so **one small table holds the answer for every push there can be**. The height at a place and a time is the waves plus the sum over the
pushes of the last seconds. That is a function, not a simulation: the server, every player and the GPU ask it the same way.

Tried with numbers before writing any of it in the engine (a table of 256x256): at 4 m/s the highest waves lie at 17.8 degrees from the
course, where Kelvin says 19.5; at 8 m/s at 12.0, narrower as it must be; a curve bends the wake by itself. One push of one
metre for every metre of the way leaves a smooth wake, one for every two metres leaves faint ripples. Those angles were measured in Python; in the engine the wake has been looked at, not measured. Its weakness: it knows neither walls nor how waves
slow down in shallow water, so a wake goes through a pier. It shrinks where the water is less than about a metre deep, and ends at the shore.

**What it costs.** The last 4096 pushes are kept. Eight in a row of the same mover share one circle, and a place only asks those whose rings can
have reached it. With 20 boats and 40 swimmers near each other, about 3000 pushes, one height
takes 3 to 4 µs, and 1.1 of that are the waves. Without the circles it took 8 to 19. A grid of cells was thought of and left out: rings are wide, so every
push would lie in very many cells. For the picture a shader adds them up in two maps of
512x512 points around the eye, 20 and 80 cm apart; the whole water took 1.42 ms with that load. Nobody sees a push end: it fades over the last 40 %
of its life.

**What went wrong first.** Whoever swam on the spot stood in a wake a metre deep that lifted them. Two causes: bobbing up and down counted as a way
through the water, and each push stood for a long time of gentle pressing, which at slow speeds is one hard blow. In nature those waves cancel each other out,
so a wake now fades when `gravity * size / speed²` gets larger than 1. `check` measures it: no wake is higher than what makes it is wide.

The server and a player do not have quite the same wakes: a player lets others push where it sees them, which is a moment ago. Whoever joins
late sees no older ones.

**Foam behind things** comes from the air that they mix into the water. Much of it lies on top as foam, a little only makes the water milky. It
drifts to both sides in two arms. How fast it drifts and fades was chosen by looking, not taken from a source.

**Floating.** `engine/physics/fluid.zig` cuts a box into pieces no longer than 1.6 m, asks once for the surface over each, and lifts and brakes its eight
corners. Weak: a light body has to move no water aside when it starts to move, so very light things bob too quickly.

## Foam

All that ship a sea keep foam on a grid that stays (War Thunder, Sea of Thieves, Crest, Mao and Wu). None that I read has anything better.
What they put in and take away differs:

- [Sea of Thieves, Ang and others 2018](https://doi.org/10.1145/3214745.3214820) [P]: compares depth in a window around the camera, so foam lies around everything that
  cuts the surface; blurs it a little in each picture.
- War Thunder: energy that a breaking wave leaves behind. It also makes the water *milky*, because bubbles are inside of it.
- Mao and Wu: carried by the speed of the water, fades by diffusion.

We take the grid around the eye, fed by things in the water, carried by its flow. It is only to be looked at, so the server needs none. Foam of
the beach stays a function of the wave that made it: sharp at any distance, and no memory.

## Where we are worse than the best, plainly

1. **Glitter.** A picture of slopes is looked up with 8 samples when seen flat, and the difference *between* those samples is lost: the far sea is too
   smooth, and it sparkles. The cure is to store the square of the slope, which may be averaged, and take the variance afterwards (Olano and Baker,
   LEAN mapping 2010 [M]; the same trick stands in Dupuy and Bruneton, equations 7 and 8). A few lines, no more time. **Done.**
2. **No foam around what stands still**, like a rock or a pier. What moves leaves a wake and foam now.
3. **Foam of the open sea repeats** with its square and never drifts. The grid above hides that near the eye.
4. **No wave curls over.** Right for flat beaches, wrong for steep ones and for storms.
5. **The water does not get milky** where a wave breaks. Behind boats it does.
6. The spectrum is simple. Horvath's would give calmer long waves and livelier short ones.

## Mirrors

A ray for every pixel of water cost 3.8 of the 4.9 ms that a lake took. Looking for the mirrored thing in the finished picture first
([McGuire, Mara 2014](https://jcgt.org/published/0003/04/04/) [P]) shows people and palms too, which rays do not know, but saved nothing: the few pixels without an
answer lie scattered, and each holds up its neighbours. So what *calm* water would mirror is worked out once for the picture, with 256x256 rays that
lie close together, and every wave looks up its own direction there. Whole pictures of `waha`, three
rounds in turns: the lake 12.92 ms before and 9.65 after, from high above the sea 8.61 before and 9.06 after, under water no difference to speak of.
So the far sea pays 0.45 ms for looking into the picture, where it mostly finds sky. Weak: things outside of the picture are only what rays know, so no people and no palms made of leaves.

## What we do that none of these does

- **Waves that find the beach by themselves**: from the height of the ground alone comes when a wave arrives everywhere (fast sweeping, [Zhang, Zhao, Qian 2004](https://ww3.math.ucla.edu/camreport/cam04-37.pdf) [P], equation 2.3),
  how high it is and where it breaks. Horizon has artists for that, War Thunder one distance. 512x512 points, made once in 70 to 85 ms (0.5 to 0.6 s for debugging). Believed
  to be better, and seen in pictures; nobody has measured it against a real bay.
- **Wet sand as a function of the last five waves**: how high each came, and how long ago. No memory, right at any distance.
- **Every size of the squares is worked out, not averaged**, so no wave is lost without its share of roughness being counted. 0.38 ms.
  Counted, an FFT of the same size needs nearly as many steps, so it would gain little; not tried. Better only near the edge of what a pixel sees.

## So the plan

Answer to the four questions: the sum of waves stays for the open sea, and breaking waves are a second kind that takes over by depth; wakes are a third
part of the same sum, on the server as well; foam that drifts is a grid around the eye; and glitter gets its missing variance.
Order: variance, pushes and wakes, the grid of foam, milky water, then under water.
