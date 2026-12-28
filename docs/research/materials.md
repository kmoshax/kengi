# Scanned materials: what the best do, and what we take

Read on 2026-12-25. **[W]** read whole, **[P]** read in part, **[S]** only a summary, or what another paper says about it, **[M]** from memory. Times
of others are on their cards. Ours are from an RTX 4050 Laptop with 6 GB at 1600x900, and from 12 threads, with other programs running beside it.

**Did not open**, so nothing here rests on them alone: Heitz and Neyret 2018, Golus 2017, Mix-Max 2024 and Wendling 2025 (their pages refused or were
gone), LEAN 2010 (broke off). No other packer was run, so how fast ours is beside them is unknown.

## The three questions, answered

**Which way hides best that a picture repeats?** Hexagons whose edges follow the heights: what we have since `13ad951`. Tried on five of our scans,
5 by 5 pictures wide. *Repeats* is how much a picture is like itself one width further, *strip* is where two patches are seen through each other.

| Way | Repeats | Strip | On the card, whole scene |
|---|---|---|---|
| the picture as it is | 1.00 | – | 1.37 ms |
| two reads and noise (Quilez, our first version) | 0.52 to 0.55 | 27 % | 1.39 ms |
| hexagons, bright wins (Mikkelsen 2022) | 0.01 to 0.03 | 9 % | 1.85 ms, all three patches read everywhere |
| hexagons, histogram kept (Heitz and Neyret 2018, Burley 2019) | 0.01 to 0.04 | 29 % | not tried on the card, needs tables too |
| **hexagons, the higher wins (ours)** | 0.01 to 0.03 | 7 % | **1.52 ms**, only patches that can show are read |

So the way by Quilez was wrong: half of the repeating stayed. In rock nothing is left to see. In leaves on the ground the twigs are whole, but *large
stains* of green and orange show the shape of the hexagons from far away. No way in the table cures that, because it is in the scan.

**How much worse is our packing than the best?** Other packers may not be downloaded here, so we wrote one that tries nearly every possibility, only to
count what it misses. Crops of 512x512, all four numbers together, in dB:

| | Rock | Leaves on the ground | Mossy rock | Grass | Sheet of leaves | Fern |
|---|---|---|---|---|---|---|
| ours (ways 5 and 6 of BC7) | 43.9 | 40.8 | 41.4 | 35.7 | 46.1 | 43.0 |
| with way 4 too, searched | 44.5 | – | – | 37.4 | 47.4 | 45.5 |
| the limit of BC7 | 44.6 | 41.5 | 42.7 | 37.8 | 49.0 | 48.3 |

For ground and rock we are 0.6 to 1.3 dB below the limit, which nobody sees. **For grass and leaves it is 2 to 5 dB, and that is worth curing.**
How our time compares with bc7e or ISPC is not known.

Way 4 is built since, and gives less than the search promised. On other crops of 512x512 than those above: grass 33.0 dB before and 33.9 after, with
2.9 dB more in its fourth number, a sheet of leaves 43.9 and 44.5, with 3.8 dB more in its edges. It takes 10 to 45 ms on one thread, before 9 to 20.

**60 materials of 4096 pixels on 6 GB?** They are 64 MB each, 3.8 GB together, so they do not fit beside anything else. We had halved *all* until they
took less than 640 MB, so each would have 1024 pixels, and 400 MB would stay empty. Now whichever has the most pixels for each metre is halved first.
4096 is hardly ever seen: on a screen 1080 high a scan of 2 m needs 1024 pixels from 1.5 m on, 2048 from 0.75 m, and 4096 only nearer than that. It
pays only for scans of 15 to 20 m, which are blurred nearer than 5 m today.

## Repeating, and patches that meet

| Method | Who, when | Gives | Costs | Take it? |
|---|---|---|---|---|
| Hexagons with random parts of the picture | [Mikkelsen 2022](https://jcgt.org/published/0011/03/05/) [W] | no repeating, any picture, no preparing | 3 reads for each picture, no times given | **have it**, with heights instead of brightness |
| Blending that keeps the histogram | Heitz, Neyret 2018 [S, the page refused us], [Burley 2019](https://www.jcgt.org/published/0008/04/02/) [P] | no grey strips in noise such as sand | 3 reads and a table; colours apart may turn (red flowers in grass) | no: wide strips, and ghosts in whatever has shapes, as Burley says himself |
| Each size of detail has a strip of its own width | [Wronski 2025](https://arxiv.org/abs/2502.13945) [P] | no ghosts, and no hard edge between stains | up to 0.13 ms at 4K on an RTX 4090 | a small form of it: only the widest detail apart. Softens our stains (edge 0.86 instead of 1.06 of what the scan has itself), one more read for each patch |
| The larger of two priorities wins, also right when small | [Mix-Max, Fournier, Sauvage 2024](https://diglib.eg.org/handle/10.1111/cgf15193) [S] | what we do with heights, and correct from far away | two more numbers in each size | later. Ours is not correct from far away, but there the patches look alike |
| Random choice of one patch or side | [Pharr and others 2024](https://arxiv.org/html/2407.06107v1) [P] | one read instead of up to nine | noise that needs something like DLSS over time | no: we have nothing that gathers over time |

## Leaves

| Method | Who, when | Gives | Costs | Take it? |
|---|---|---|---|---|
| Fill small sizes up until they cover as much | [Castaño 2010](http://the-witness.net/news/2010/09/computing-alpha-mipmaps/) [W] | leaves do not vanish | nothing | had it, thrown away, see below |
| The greatest of a distance field | [lisyarus](https://lisyarus.github.io/blog/posts/exploring-ways-to-mipmap-alpha-tested-textures.html) [P] | keeps shapes longest | nothing | no: covers more and more, and leaves on one sheet run into each other |
| A threshold by chance, fixed to the leaf | [Wyman, McGuire 2017](https://research.nvidia.com/sites/default/files/pubs/2017-02_Hashed-Alpha-Testing/Wyman2017Hashed.pdf) [W, the slides] | the true cover at every distance, in the mean | 0.08 instead of 0.06 ms | **have it**, only where no single edge can be seen |
| Cover given to the samples of a pixel | Golus 2017 [S, the page refused us] | calm edges near the eye | nothing where samples are there anyway | **have it** (`samplesOf`) |
| Light that spreads inside of a leaf | [Habel and others 2007](https://www.cg.tuwien.ac.at/research/publications/2007/Habel_2007_RTT/Habel_2007_RTT-Preprint.pdf) [P] | veins and shadows seen from the back | 3 more numbers for each pixel, prepared | no. Their simple model, light from behind times what comes through, is what our `through` is for |

Measured on our sheets: filled up, a fern that covers 0.14 covers 0.09 at 32 pixels and 0.08 at 16. Averaged and cut it covers nothing at 16. By chance
it is 0.14 everywhere, and that is what we do now: sheets that had looked like solid walls from far away keep their holes.

## Bumps

| Method | Who, when | Gives | Costs | Take it? |
|---|---|---|---|---|
| Lost length of a normal becomes roughness | [Toksvig 2004](https://developer.download.nvidia.com/whitepapers/2006/Mipmapping_Normal_Maps.pdf) [P] | far bumps do not glitter | nothing, done while packing | **have it** |
| Two slopes and their squares | LEAN, Olano, Baker 2010 [S] | also bumps that all run one way | 5 numbers in each pixel | no: only water and brushed metal need it |
| Roughness from how fast the normal changes on the screen | [Tokuyoshi, Kaplanyan 2021](https://www.jcgt.org/published/0010/02/02/) [P] | no glitter on thin round things, which no picture knows of | a few lines, no reads | yes, but in `lit.slang`, so `light` decides |
| Rays through the heights | parallax occlusion [M], [newer ways for rays 2025](https://arxiv.org/html/2502.02011v1) [P, 12 ms and more on an RTX 4090] | stones that hide each other | 8 to 30 reads for each pixel [M] | not now. It cannot change outlines, so stones made of triangles are better, and `valley` has those |

## Loading only what is seen

| Method | Who, when | Gives | Costs | Take it? |
|---|---|---|---|---|
| Each scan gets the size that it needs | ours, below | the budget is used, near scans stay sharp | nothing | **yes, now** |
| Shaders say which size they read, a thread loads it | [Godot, experimental](https://docs.godotengine.org/en/latest/tutorials/rendering/texture_streaming.html) [P], [Unity](https://docs.unity3d.com/2022.2/Documentation/Manual/TextureStreaming) [S] | 60 of 4096 fit, as only a few are near | one number for each material, read back later | **next**, when a game names more than fits |
| Only the tiles that are seen | [sampler feedback, Microsoft](https://microsoft.github.io/DirectX-Specs/d3d/SamplerFeedback.html) [P] | huge pictures that never repeat | a second table for each picture, much code | no: our pictures repeat, so nearly every tile of a size is seen at once |

Discarding 99 % of such answers still tells enough (Microsoft), so one pixel in 64 would do. Our packed files already hold their sizes one after the other.

## Painted pictures over scans

A small picture from an old game says *what is where*, and a scan has everything small. Read on the same day:

| Who | How | What we take |
|---|---|---|
| Quake II RTX [P, its README] | text files for each picture, edited while the game runs, and pictures for bumps and light beside each | the text file: `about.json` |
| RTX Remix and the remaster of Painkiller made with it [P] | a network makes pictures larger and guesses bumps, roughness and heights | nothing. They say themselves that roughness is the weakest, that heights work only on large flat things, that metals are done by hand, and that painted shadows have to go |
| Overgrowth, detail textures [P] | small things from other pictures, coloured by how far these differ from their average | colour is the picture times a scan whose average is white |

Tried on some 20 surfaces, first on paper and then in the engine:

- **Two scans in one picture, divided by colour** (`second.like`), such as timber and plaster: clean on all three walls we tried, once islands are
  taken away. It fails where both have the same colours, such as wallpaper above panels, so a height can be named instead (`second.below`).
- **Bright is high** is wrong nearly everywhere: it makes dents of dirt and bumps of light.
- **Narrow, dark and long is a gap** (`seams`): right for planks, usable for stones, wrong for wallpaper, so only a picture that says so gets it.
- **Old pictures have noise that is as large as a finger** from near. `soft` takes it out, but not across the edge of the second scan, nor out of gaps.

- **A picture with few pixels on a metre is worse than nothing near by**: cracks two pixels wide become black worms as thick as a finger. Below 130 pixels
  a median takes out whatever is narrow, below 70 whatever is narrower than five pixels. Stains stay, and the scan says everything small.
- **Of bricks and stones only the large patches are wanted**, or the bricks of the picture lie across those of the scan. They also go 60 % of the way
  to their average, because a strong stain that comes back every three metres is seen at once.
- **Old glass** (`glass.png` beside the picture): smooth, dark behind, waves a hand wide, dirt that has run down and stays at the frame. It mirrors by
  rays what the scene has, so a map that ends behind a wall shows its bare end in the panes.

Cost on the card when one wall fills 1920x1080: a scan 1.75 ms, a picture over it 1.79, with a second scan 1.88. Memory of 512x512: 0.35 MB, twice
that with bumps of its own.

## How much light real things send back

Read on 2026-12-28. The share of all light, from 0 to 1. Colours in our pictures mean the same, so they can be compared.

| | Published | Our city before | Now |
|---|---|---|---|
| asphalt | new 0.05, old 0.10 to 0.20: [Heat Island Group](https://heatisland.lbl.gov/node/21) [W]; 0.14 in place on a [schoolyard](https://arxiv.org/pdf/2408.08317) [P] | 0.16, beige | 0.11, grey, dust only here and there |
| concrete, also roofs | new 0.30 to 0.50, old 0.20 to 0.35: the same [W]; pavers 0.23 [P] | 0.17, green as moss | 0.19 to 0.22, and the city dyes it paler |
| plaster, before it is dyed | nothing found that we trust | 0.75, the same everywhere | 0.72, with stains under sills, repairs and dust at its foot |
| bare brick | nothing found that we trust | 0.19 to 0.21, pink | 0.13 to 0.17, orange to brown |

Colours of brick, plaster and leaves were set by eye beside photographs of the same city, which is weaker than measuring. There are measurements for a
shooter ([Chan 2015](https://blog.selfshadow.com/publications/s2015-shading-course/chan/s2015_pbs_cod_aw_notes.pdf)), but the file did not open.

What it taught us:

- **A city needs pictures as wide as a house.** A picture of 2.5 m has one dark spot, and a street shows it thirty times. So a program paints pictures
  of 14 to 20 m, with stains, repairs and cracks where they belong, and a scan below them gives what is seen at arm's length:
  `games/madd/tools/city/surfaces.py`.
- **The scan below must be even.** Its own large stains multiply with the painted ones, and plaster looked like the skin of a leopard.
- **A picture and the colour it is dyed with belong together.** Whoever changes the mean of one must tell the other. Grey roofs that were dyed for a
  brown picture became lilac.

## Where we are worse than the best, and what a cure costs

1. The colours of grass and leaves still lose more than they must, though way 4 is built: it gave 0.6 to 0.9 dB where 2 to 5 were missing.
2. Stains that show hexagons: first try to make the widest stains weaker while packing, which costs nothing later. If not enough, Wronski's way.
3. Loading by what is seen: some 400 lines, and pictures must be exchanged without waiting for the card. Not before a game needs it.
4. Shadows and light that are painted into old pictures stay there, and our light falls on top of them.

## What we do that nobody we read does

- **Heights decide where patches and sides meet, and which of them are read at all.** Measured: the narrowest strips, and 0.33 ms less than reading all. The
  detail kept in a strip is a little better than Mikkelsen's (0.70 to 0.81 against 0.65 to 0.70), and Burley keeps more (0.77 to 0.89).
- **A look at the heights that finds rows by itself** was believed right, and is thrown away: it held for the first 50 scans, then missed bricks (0.06,
  where planks reach 0.8) and could not tell shingles (0.35) from cobbles (0.31). `about.json` says it now, beside the width.
