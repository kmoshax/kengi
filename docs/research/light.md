# Light: what the best do, and what we take

Read on 2026-12-25. **[W]** read whole, **[P]** read in part, **[S]** only a summary or the project's page, **[M]** from memory, because it was not
opened. Times are those of the authors, on their cards. Ours are from an RTX 4050 Laptop at 1920x1080.

Our worlds decide: kilometres wide, full of leaves that move, with a sun that wanders, and nothing baked. Many good methods fail on one of the four.

## How a surface gets its light at all

| Method | Who, when | Gives | Costs | Take it? |
|---|---|---|---|---|
| Forward: each thing is lit while it is drawn, 4 samples a pixel | ours until now | calm edges, clear things for free | light is paid again for everything that something else hides later, and for each corner of a leaf; every piece writes its own light | no longer, see "The decision" |
| **Thin picture: things say what they are, light comes once a pixel afterwards** | all of the big open worlds: [AC Shadows, Ubisoft 2025](https://advances.realtimerendering.com/s2025/content/Advances%202025%20-%20Raytracing%20the%20world%20of%20Assassin%27s%20Creed%20Shadows.pdf) [P] | one place for all light, and what is needed to gather over time, for corner shade and for mirrors | 20 bytes a pixel here; clear things still need the old way | **yes** |
| Visibility picture: only which triangle is seen | [id Tech 8, Sousa 2025](https://www.advances.realtimerendering.com/s2025/content/SOUSA_SIGGRAPH_2025_Final.pdf) [W], [the new DOOM](https://developer.microsoft.com/en-us/games/articles/2026/04/variable-rate-compute-shaders-doom-the-dark-ages/) [S] | nothing hidden is ever painted, best for triangles as small as a pixel | the three corners are worked out again in each pixel, and every piece needs a second way to find them | not now: our blades, leaves and waves are not stored anywhere, they are worked out. It can come later for one piece alone, because it ends in the same thin picture |

## Bounced light

| Method | Who, when | Gives | Costs | Take it? |
|---|---|---|---|---|
| **Probes in a grid, a few rays each, kept over time (DDGI)** | [Majercik and others 2019](https://jcgt.org/published/0008/02/01/) [P] | soft light from everywhere, no noise, clear things too | 2.6 ms on an RTX 2080 Ti for 8192 probes of 64 rays, glossy light not counted | we have it: up to 262144 probes, 48 rays, 0.4 ms on the maps of mokaa, see [real-maps.md](real-maps.md) |
| The same in several grids, each larger than the last | id Tech 8 [W]: 6 grids of 16x16x16; AC Shadows [P]: 10240 probes, the largest grid 512 m | bounced light for hundreds of metres | id: 2.05 ms on a PS5 with everything below; AC: probes 0.4 to 1.2 ms | **later**: today we have one grid and a good guess beyond it |
| One ray a pixel, at half size or less, that ends in those probes | the same two, [Lumen 2022](https://advances.realtimerendering.com/s2022/SIGGRAPH2022-Advances-Lumen-Wright%20et%20al.pdf) [P] | small shade between things: what a grid with metres between probes can never see | id: within the 2.05 ms; AC: 1.9 ms on an RTX 4070; Lumen: 2.8 to 6.4 ms on a PS5 | **the next large step**, first along the depth picture only: AC finds 38 % of all hits there |
| Light kept at the places that rays hit (hash of 25 cm cells) | id Tech 8 [W], [SHaRC](https://github.com/NVIDIA-RTX/SHARC) [S] | many bounces almost free | id: 14 MB; SHaRC: 160 MB | with ray query, not before |
| Radiance cascades | [Sannikov](https://github.com/Raikiri/RadianceCascadesPaper) [P]; in worlds of three dimensions: [Freeman and others 2026](https://arxiv.org/abs/2607.20384) [P] | sharp near, wide far, no noise | 8.6 ms, and 11.5 ms with leaves, on an RTX 3080 Laptop; things that move are left for later | no: too slow, and leaves are its worst case |

## Shadows of the sun

| Method | Who, when | Gives | Costs | Take it? |
|---|---|---|---|---|
| **Maps around the eye, each larger than the last** | everybody; fitted to what is seen: Lauritzen and others 2010 [W] | sharp near and far | ours: six maps up to 12 km, 0.4 ms in a world of blocks, 0.9 to 3.2 ms in a forest | we have it. Fitting them to the depth of the last picture is worth a try: sharper, and fewer leaves are drawn |
| Pages made only where they are seen | [Virtual shadow maps, Unreal](https://dev.epicgames.com/documentation/en-us/unreal-engine/virtual-shadow-maps-in-unreal-engine) [P] | centimetres everywhere | lives from pages that stay: their own pages say that a moving light throws all of them away, and leaves that move do so in every picture | **no**: our forests wave and our sun wanders, so nothing would stay |

## Sky, air and clouds

| Method | Who, when | Gives | Costs | Take it? |
|---|---|---|---|---|
| **Air measured from what gas, ozone and haze do, in small tables** | [Hillaire 2020](https://sebh.github.io/publications/egsr2020.pdf) [P] | every hour of the day is right by itself, also at the horizon and from above | 0.31 ms on a GTX 1080 | **done** in this work: one table of the sky and eight numbers for light that scatters again |
| A box of air in front of the eye | [Wronski 2014](https://bartwronski.files.wordpress.com/2014/08/bwronski_volumetric_fog_siggraph2014.pdf) [P] | beams of light between trees, lamps in fog | 1.1 ms on a console | yes, for beams: with the sun's shadow maps, at a small size |
| **Rays through clouds made of noise, half the size, gathered over time** | [Frostbite, Hillaire 2016](https://media.contentapi.ea.com/content/dam/eacom/frostbite/files/s2016_pbs_frostbite_sky_clouds.pdf) [P], [Nubis 2022](https://advances.realtimerendering.com/s2022/SIGGRAPH2022-Advances-NubisEvolved-NoVideos.pdf) [P] | heaps with grey undersides, thin edges, light through them, shadows that wander | 1.6 ms on an Xbox One with 16 steps; Nubis: 2 to 3 ms on a PS5 | **yes**, Frostbite's: exact light within a step, two lobes, three rounds of scattering |
| Clouds as a grid of stored cells | [Nubis cubed 2023](https://advances.realtimerendering.com/s2023/Nubis%20Cubed%20%28Advances%202023%29.pdf) [P] | clouds one can fly through | 2 to 4 ms on a PS5, and artists who model them | no: nobody flies here |

## Edges, and drawing fewer pixels

| Method | Who, when | Gives | Costs | Take it? |
|---|---|---|---|---|
| 4 samples a pixel | ours until now | edges of triangles, at once | 66 MB for each picture, and nothing against glitter or veins of leaves | goes with the thin picture |
| **One sample, moved a little each time, gathered over time** | [Karis 2014](https://advances.realtimerendering.com/s2014/epic/TemporalAA.pptx) [P], the [survey of Yang, Liu, Salvi 2020](http://behindthepixels.io/assets/files/TemporalAA.pdf) [W] | 8 to 16 samples, also inside of surfaces, and noise becomes smooth everywhere | 0.14 ms on an RTX 2080 Ti | **yes**. Needs the movement of everything, water most of all |
| The same with fewer pixels drawn than shown | [FSR 3.1](https://gpuopen.com/fidelityfx-super-resolution-3/) [S]; DLSS and FSR 4 [S] | half of the pixels | FSR 3.1: 0.5 ms on a 7900 XTX, 1.2 to 1.7 ms on a 5700 XT | **ours first, for all cards**: 67 % when a card cannot keep up. DLSS weighs 59 MB, twice what the engine may, and FSR 4 is only for one maker |

## The decision: does forward drawing stay?

Measured in the valley, from the meadow at the edge of the forest: one sample a pixel, only the world (the whole picture takes 10.7 ms).

| What was changed | World |
|---|---|
| nothing | 7.4, 7.7 ms |
| a quarter of the pixels | 4.0, 4.1 ms |
| no light on ground, blades, leaves and stems, only a colour | 4.1, 4.2 ms |
| no shadow map read at the corners of blades and leaves | 6.4 ms, one turn |
| no light, and a quarter of the pixels | 2.3 ms, one turn |
| nothing, but four samples a pixel, as today | 9.7 ms, one turn; that build also had the newest water |

Taken apart, the 7.5 ms are: 1.7 for corners, 1.15 for light at corners, 2.4 for painting pixels, mostly blades over blades, and 2.2 for light and
soils in pixels.

- **Forward stays only for what has a look of its own or lets light through**: water, glass, hair, drawn faces, smoke. They call the same function for
  light.
- **Everything solid goes into a thin picture**: colour and roughness, normal, how open it is and how much light goes through it, and how it moved by
  itself. The 3.3 ms of light become one pass over 2 million pixels. *Believed*: 1 to 1.5 ms, and about 6.5 ms for the world instead of 9.7. To be
  measured with the plants first, before any other piece moves.
- **A visibility picture would not pay here**: it saves painting, but works out three corners for each pixel again, 6 million in all, and a corner of
  a blade asks for soil, neighbours, wind and height. It pays where corners lie ready in memory. The same thin picture can take its result later.
- **What suffers first is thin hair and wires.** Standing still, 8 to 16 samples over time can show them better than 4 at once, though Karis names
  thin lines that flicker as his unsolved problem. In quick turns, and where something was hidden a moment ago, one sample shows them torn for some
  pictures. So nothing goes to `main` before both ways were filmed side by side: a head against the sky, palms, wires, a meadow, still and turning.
  The cure to try is never to draw a thing thinner than a pixel, but clearer instead, as our stems already do in part.

## The other questions

**Are probes still right in worlds of kilometres, full of leaves?** Yes: both of the newest large engines have them, AC Shadows for forests. But
theirs lie in several grids, and rays from the pixels add the small shade. Ours stop at one grid, and its rays do not see trees, so a forest floor is
dark only because each plant says how much of the sky it hides.

**Six maps, or pages?** Six maps. Pages live from standing still, and nothing here does.

**Does the air follow real numbers, and does it matter?** It did not, and it did. By eye the horizon had been 1.8 times too blue, and under a sun of
12 degrees six times too dark beside the glow that was painted around it. Now gas, ozone and haze have their measured numbers, and evenings became
right without any colour chosen for them.

**Fewer pixels, gathered up?** Yes, but only after movement is known everywhere. What is thinner than a pixel is missing in some pictures, and then
thrown out of the memory: the survey names it as the weakness of the whole family. Our blades grow wider as they get fewer, and stems are never
thinner than 0.8 of a pixel.

## How bright things are out in the sun

Read on 2026-12-28, for a city in Egypt whose pictures looked milky first, then burnt and blue.

| What | Published | Ours now |
|---|---|---|
| Sun and sky on level ground | 100 000 and 20 000 lux: [Frostbite 2014](https://blog.selfshadow.com/publications/s2014-shading-course/frostbite/s2014_pbs_frostbite_slides.pdf) [P]. They check it with the rule of f/16, 1/125 s and ISO 100 | 3.7 to 1 with the sun 40 degrees high and 2.5 to 1 at 24 degrees, both in air that is too clean. Not measured again with more haze |
| Haze over Cairo, as optical depth | 0.36 on average at 500 nm from 2005 to 2025: [AERONET, not reviewed yet](https://www.researchsquare.com/article/rs-10221359) [S]; 0.24 at 550 nm in winter: [El-Metwally 2010](https://modarch.gsfc.nasa.gov/sci_team/pubs/abstract_new.php?id=00297) [S] | `dust` 0.08 was 0.14, as over clean mountains. 0.23 is 0.25. In `air.zig` it is 0.1 times 50 to the power of `dust` |

What it taught us:

- **Clean air is why shade was blue and sun yellow.** Haze takes from the sun and gives to the sky, and what it gives is nearly white. No other white
  of the film can mend both at once.
- **Shade beside sunlight stays two or three steps darker.** Lifting it in the finished picture is what looked milky. Only what is darker still, such as a
  room seen from the street, may be lifted: `takenIn` in `finish.slang`.
- **Light that bounces needs the real colour of walls.** Rays knew the picture of a wall but not what the city dyes it with, so all walls sent back
  too much, and narrow streets had no depth.
- **Corner shade must reach as far as things are large**: 0.8 m suits a room, but stalls and balconies float. It is 2.5 m now, at the same price,
  because it takes as many samples.
- **A higher sun costs time**: 0.5 ms in narrow streets, because each pixel in the sun asks a ray whether something touches it.

## Where we are worse than the best, plainly

1. **Small shade is a guess.** Corner shade darkens the finished picture, also where the sun shines. The best send a ray from each pixel.
2. **Light is written six times**, and the six disagree: lamps do not light hills, flashes do not light plants, no soil shines.
3. **Nothing is remembered** from one picture to the next, so every method that gathers is closed to us, and leaves flicker.
4. **Every pixel asks every lamp**, and sends a ray for every flash.
5. **Trees and people throw no bounced light and appear in no mirror.** The others keep a coarse copy of everything for rays.
6. **Mirrors are rough guesses** except on water. AC spends 3.2 ms on them, more than we have.

## What we do that none of these does

- **Rays ask the world itself**: grids of blocks, heights and boxes, instead of a copy. No memory and never late, but slower for each new form.
  *Believed* to be right for blocks and hills, not measured against ray query.
- **A probe knows the distance to the walls along six axes**, which keeps light out of closed rooms without storing a picture of distances. *Seen* in
  pictures of the shooter; DDGI's way was not built beside it.
- **Beyond the last probe, one probe of the open land takes over** without a border. *Seen* in pictures. In a deep valley it must be too bright.

## So the plan

1. The thin picture and one function for light, piece by piece. A piece that has not moved yet goes on as before. Corner shade then takes away only
   bounced light.
2. One list of lamps with colours of their own, sorted into tiles, flashes among them.
3. Movement of everything, one sample gathered over time, then fewer pixels.
4. A shadow map close around what a piece names, such as a head or hands: less than 1 mm a texel. The maps of the world end at 12 mm.
5. Clouds by Frostbite's way, and their shadows. Beams by Wronski's.
6. A ray along the depth picture for each second pixel, for small shade and mirrors. More grids of probes when a world asks for them.
7. Ray query where a card has it, but not for the probes: see [real-maps.md](real-maps.md).
