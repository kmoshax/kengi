# Ground and plants: what others know, and what we do about it

Read on 2026-12-25, in about an hour. Our own code then at `3d1b421`, and where it says so at `333ee66`. Our card is an RTX 4050 Laptop, pictures are 1920x1080 with 4 samples.
Times of others are from their cards and may not be compared with ours, only their proportions.

How much of it I read: **[W]** whole. **[P]** in part, or as a summary of the page made by a tool. **[A]** only the abstract, because the paper
could not be had freely or did not load. **[S]** not opened: only what news or a search page say about it. **[M]** from memory. The last two are
places to start reading, no proof.

## What follows from it

1. **Leaves chosen by what a pixel shows stay.** In what I read I found no better answer for near trees on a card like ours.
2. **A crown needs a body.** Few large leaves alone never close, so the ground shines through, light has nothing to end at, and what lies behind
   is drawn for nothing. Everybody who draws far forests has something closed there: volumes, voxels, height fields. We had nothing, and now have
   one closed form for each model.
3. **Far trees merge.** Of four trees one stays and is twice as wide, by the same rule as for leaves. No second technique, no pictures of trees.
4. **Rays hit the bodies.** They are few, small and known without a structure of their own.
5. **The ground's way of dividing itself stays** until somebody measures that it is what costs. Colouring it takes 0.3 ms in a meadow and 1 ms from
   above. What its triangles take alone was not separated yet.
6. **What a match works out at its start is kept in a file**, under the hash of the program. The valley began with 84 seconds of work for each
   program, and now with 0.05.

## Methods

| Method | Who, when | What it gives | What it costs | We have it | Take it? |
|---|---|---|---|---|---|
| Fewer, larger leaves in random order | [Cook and others, 2007](https://history.siggraph.org/?p=115388) **[A]** | no steps between levels, one list per tree | made for films, no times for cards | yes, on the card, for each picture | keep. We still lack its correction of contrast: large leaves vary too much in colour |
| Leaves join into larger pictures of leaves | [BroadLeaf, Tencent](https://80.lv/articles/broadleaf-developing-a-real-time-solution-for-rendering-trees/) **[P]** | keeps the look of a clump better than one large leaf | 2.5 to 4 ms for 2,000 trees on an RTX 3090; baked per tree, mesh shaders, trees stand still | no | no: baking and memory per tree. Our second choice when bodies are not enough |
| Trees of shared parts, far ones as voxels | [Nanite Foliage, Epic, UE 5.7](https://dev.epicgames.com/documentation/en-us/unreal-engine/nanite-foliage) **[P]** | one way from the leaf to the horizon | a tree shrinks from 3.5 GB to 29 MB; needs drawing in compute; normals flicker and are smoothed over time | shared parts: we copy whole trees, 16 models | not now: a second renderer. The idea of a closed thing far away: yes, as bodies |
| Voxels in a tree, drawn by rays | [Aokana, 2025](https://arxiv.org/html/2505.02017v1) **[P]** | cost follows pixels, not trees | about 6 ms on an RTX 3060 Ti; nothing may move | no | no: our trees move |
| Forest as height and light fields near, as a shader on the ground far | [Bruneton and Neyret, 2012](https://diglib.eg.org/handle/10.1111/v31i2pp373-382) **[A]**, [appendix](https://maverick.inria.fr/Publications/2011/BN11a/more_details.pdf) **[W]** | light of a whole forest: bright rims, dark gaps, right from every side | 181 pictures of every tree | no | the pictures: no. That far crowns need light from the shape of the whole roof: yes |
| Forest as slices of a volume | Decaudin and Neyret, 2004 and 2009 **[S]** | dense forest without gaps | overdraw, and large pictures | no | no: bodies do the same |
| Trees that grow on the card in every picture | [Kuth and others, 2025](https://gpuopen.com/download/Real-Time_GPU_Tree_Generation.pdf) **[S]**: the file did not load | nothing stored: 52 kB instead of about 35 GB | 3.13 ms on an RX 7900 XTX; work graphs, which Vulkan has only from AMD | growth yes, once at the start | no: 16 models take 17 MB |
| Rays through a million trees | [NVIDIA, 2026](https://wccftech.com/nvidia-releases-rtx-mega-geometry-forest-demo-with-60-million-animated-plants-running-at-over-60-fps-on-an-rtx-4090-with-just-6-gb-of-vram/) **[S]** | true light in a forest of 25 km² | 6 GB, 60 pictures a second on an RTX 4090 | no | no: far beyond our card |
| Growth from angles and lengths | Weber and Penn, 1995 **[M]** | any tree from a page of numbers | nothing while playing | yes | keep |
| Growth toward light and room | Runions and others, 2007 **[M]**; Makowski and others, 2019 **[S]** | trees at the edge of a forest differ from those inside | more to grow, more models | in small, since `d4d73fd`: each kind grows alone, at an edge with one open side, and inside | done |
| Blades as geometry, chosen by facing and distance | [Jahrmann and Wimmer, 2017](https://www.cg.tuwien.ac.at/research/publications/2017/JAHRMANN-2017-RRTG/) **[A]** | grass that is only drawn where seen | the paper before it left out up to 75 % | yes, but not by facing | keep |
| Clumps with their own height, bend and turn | Ghost of Tsushima, 2021, only through [GodotGrass](https://github.com/2Retr0/GodotGrass) **[P]**; the talk is not free | meadows that are not a carpet; blades seen on edge are widened | nearly nothing | yes, both: tufts, patches of 2 to 15 m, and blades that turn a little toward the eye | done |
| Ground in squares that melt into each other | [Strugar, CDLOD, 2010](https://aggrobird.com/files/cdlod_latest.pdf) **[P]** | no gaps, no jumps | 60 to 120 draws, below 0.1 ms on the processor in 2010 | yes | keep. `base` moves the choice to the card |
| Ground in triangles that split on the card | [Benyoub and Dupuy, 2024](https://arxiv.org/html/2407.02215v1) **[P]** | equal triangles down to centimetres, whole planets | 0.1 ms to divide, 1.7 to 1.9 ms with colour on an RX 6800 XT | no | not now. It pays when stones and steps are shapes, not when hills are smooth |

## What is a tree, and how does one become the other unseen?

| How far | What it is | How it goes over |
|---|---|---|
| 5 m | every leaf a folded strip of 4 pieces, every twig a stick, inside a dark body that nobody sees | |
| 50 m | as many leaves as are 4 pixels long, larger for it; sticks from a third of a pixel; the body shows through the gaps, dark | the last fifth of the leaves shrinks to nothing |
| 500 m | the body, now as large as the crown and as rough as its clumps, and some leaves on its rim | the body grows from the inside of the crown outward, by the same number that takes leaves away |
| 5 km | one body for several trees, never smaller than about 6 pixels | of neighbours one grows while the others shrink into the ground |

A body is the form inside which less than a twentieth of the light arrives. Growing a tree finds it, in a few directions, from where its leaves are.

## Where do ten million trees live?

- **On disk: nowhere that anybody sends.** The game's function says what grows in a square of 4 metres, so all computers get the same. Each keeps the
  result in a file of 50 MB with the ground, only to begin faster.
- **In memory: 4 bytes for each square.** The largest world, 8 km on each side, has 4 million squares: 16 MB, and the same on the card.
  So more than 4 million need a larger world, not more memory for each tree. The valley has 1.19 million trees and 0.80 million
  bushes on 67 km², counted in its file.
- **On the card: models, and lists of what is seen**, about 145 MB together in the valley and 90 on the island with its 101 plants. That is wrong: a wood of
  ten trees pays nearly as much as a jungle. Their size must follow what a picture needed. `base` takes the lists, so it does this.
- What a world of 64 km would need is squares in tiles, made around whoever walks there. Nobody asks for it yet.

## What do rays hit?

Until today nothing, so light bounced through a forest as if it were not there. Now a ray goes from square to square, and each square
has one number: how high the crowns over it begin and end, how dense they are, and of which kind. The ray ends where it has passed so many leaves that
little light would come through. The card works these numbers out once, when something was sown: 4 bytes for each square.
Leaves as triangles in the card's own structure would be truer, but light is spread over metres here, and so are the crowns.
Bullets and feet hit the round stems, on the processor.

## Where we are worse than the best

- **Far forest.** It is closed now, but from above crowns are still a little too even, and their leaves too large.
- **Light in a crown.** Each place of leaves knows how much light comes from six directions, found once while the tree grows. What neighbours take away
  is only guessed from how it stands.
- **What is hidden is drawn.** Nanite and Aokana skip it. Inside a forest our world takes 9 of 14 ms; how much of that is hidden is not measured.
  `base` adds the skipping, and bodies hide well.
- **All trees of a kind are 6 models**, two for each way to stand. In a row one still sees it.
- **Edges by 4 samples** cost much with leaves of 4 pixels. The others smooth over time. That belongs to `light`.

## What we do that others do not

- **No levels at all**, neither made by hand nor baked: one list, and a number that falls. *Measured:* 11.4 ms for a forest edge to the horizon, everything
  drawn. *Only believed:* that nobody sees leaves grow and shrink while walking. A film must show it.
- **Hardly anything is cut out of pictures.** Only leaves and stalks right in front of the eye are. All others are shapes, so edges are clean and early
  depth works. *Only believed* to be faster: we never drew the other.
- **Where a tree stands is one function for game, physics and card.** *Measured:* bodies and bullets stop where the stem is drawn.
- **Rocks have no shape in memory.** A formula says how far each reaches in every direction, so no two are alike, and feet meet the same eight sides.
