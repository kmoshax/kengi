# Worlds of blocks up to the horizon

Studied on 2026-12-25 for `engine/pieces/blocks`. Our numbers are measured in `games/waha` at 1920x1080 on an RTX 4050 Laptop (6 GB).
How much of a source was read is in the last column of the table. "Part" means the code or the sections that decide our questions.

## The answer
- **Far copies are best made of columns with height and colour**, not of larger blocks and not of a tree for rays. A land is mostly one
  surface seen from above, and a column says that in 4 to 12 bytes, with a height that stays exact to the metre at every distance.
- **They are drawn as faces, and looked through by rays only for light.** The one fair comparison that exists (Malyshau 2026) has faces
  first on all five graphics cards.
- **Our far columns were too poor.** Each showed the one real column in its middle. All others look at everything inside. This was the
  cause of the single trees on lawn, the hard borders and the stripes on slopes, and it is repaired: see the end.

## What others do
| Method | What it gives | What it costs | Ours? | Take it? | Read |
|---|---|---|---|---|---|
| [Distant Horizons](https://gitlab.com/distant-horizons-team/distant-horizons-core), mod since 2020 | Columns of runs, 64x64 in a section, each level twice as wide. A column is made of the 4 below it: at every height the kind that most of them have, and air only if all have it. A change is marked "apply to parent" and climbs level by level, about four steps a second. A database keeps everything. | 8 bytes a run. All of the land must have been made once in full, and then lies on the disk. | Columns, runs, levels: yes. Merging: no | **The merging**, with our own rule. Not the database: our land is made faster than it is read. LGPL, so nothing is copied | Part |
| [Voxy](https://github.com/MCRcortex/voxy), mod by MCRcortex | Larger blocks: 8 become 1, and the most solid one wins. The GPU walks the tree, hides what lies behind the last picture's depth, goes down by size on the screen, and asks for what is missing. | A database again. Heights are as coarse as the blocks. All rights reserved: only learned from | Levels by distance on the CPU | Not now: we draw 1,200 parts, and choosing, loading and throwing them away takes 0.07 to 0.35 ms for a picture. Its walk is for 100,000 | Part |
| [Aokana](https://arxiv.org/abs/2505.02017), Fang and others 2025 | Pieces of 256³ as graphs in which equal parts are kept once. Rays go through them, tiles behind last picture's depth are skipped. Colour of a coarse block is the mean of the 8 in it. | 6 ms on an RTX 3060 Ti and 141 to 424 MB for scenes of 8K to 64K. **No changes while playing**, nothing see-through. The authors name wrong colours far away as open | No | The mean colour. Not the graphs | Part |
| [Sparse voxel graphs](https://doi.org/10.1145/2461912.2462024), Kämpe and others 2013 | 19 billion blocks in 945 MB, where a tree needs 5.1 GB. | Only shape, no colour, no changes. 170 to 240 million rays a second on a GTX 680 | No | No: our whole land takes 33 MB | Part |
| [Editing such graphs on the GPU](https://doi.org/10.2312/pg.20241310), Molenaar and Eisemann 2024 | Large changes at the speed of pictures, with hash tables on the GPU. | Not known to us | No | No, as above | Abstract |
| [Mixed voxel formats](https://arxiv.org/abs/2410.14128), Arbore and others 2024 | 40 formats compared: a coarse grid above small graphs is nearly always best. | Colour in every block. Built once, no changes | Our rays do the same: a grid of parts, then columns | Confirms it | Whole |
| [Six ways to draw layered land](https://arxiv.org/abs/2608.17390), Malyshau 2026 | The same land with two layers and changes, drawn in six ways. Faces win everywhere: 0.50 ms on an RTX 5070, rays through heights 0.79, rays through voxels 1.26. | Faces need the most memory (319 MB there, because three levels of the whole land stay) and the most time after a change: 5 to 10 ms, others 1.5 to 5 | Faces | **Confirms faces.** Its limit is ours too: a change costs making a part again | Nearly whole |
| [Drawing blocks as boxes with rays](https://research.nvidia.com/publication/2018-09_ray-box-intersection-algorithm-and-efficient-dynamic-voxel-rendering), Majercik and others 2018 | 20 times the speed of faces, says the abstract. | For blocks that all move and are turned. The comparison is with faces from memory, not made in the shader | No | No: ours lie still, and neighbours become one face | Abstract |
| [Binary greedy meshing](https://github.com/cgerikj/binary-greedy-meshing), cgerikj | Faces of 62³ blocks in 74 µs by looking at 64 blocks at once. 8 bytes a face, corners made in the shader, sides that look away skipped by whole groups. MIT | Needs every block at hand. Shaded corners make it slower | 8 bytes and corners: yes. We sort, which is slower | Not now: making the land takes far longer than its faces | Its README |

HashDAG (2020) could not be opened, so nothing here rests on it.

## What far land costs
Measured, everything there, seen from 60 m above the sea (1,556 parts of 32x32 columns):

| Up to | Column | Faces | Faces MB | Columns for rays MB |
|---|---|---|---|---|
| 0.4 km | 1 and 2 m | 0.14 million | 1.2 | 3.4 |
| 1.5 km | 8 m | 0.49 million | 3.9 | 6.8 |
| 6 km | 32 m | 1.08 million | 8.7 | 10.0 |
| 25 km | 128 m | 1.94 million | 15.5 | 13.2 |
| 49 km | 256 m | 2.35 million | 18.8 | 14.6 |

| 16 km as | Memory on the card | Why (not) |
|---|---|---|
| Columns, faces and rays together | about 27 MB, measured | |
| Larger blocks | about the same, estimated: there is still one top for each | At 12 km a block is 64 m high, so a range of 200 m has three steps |
| A tree or graph for rays | 141 MB for a land of 8 km in Aokana | Slower than faces, and each change has to be sorted in again |

## The questions
- **How does a change travel into coarser copies?** Distant Horizons lets it climb: every level is made from the one below, which is
  right and slow, and needs all levels stored. We write changes down in order, and every copy that lacks one is made again from the game's
  description and the changes in it, all levels at once. It is seen at 10 km after a few pictures. The price: whoever makes a part looks
  through all changes (about 1 ms for 250,000, estimated).
- **How does it reach somebody who joins later?** In Distant Horizons the player asks for sections, and the server sends them whole,
  compressed, with a limit per second. We send only the changes, because every computer makes the same land. That is far less. After a
  hundred players dug once a second for an hour there are 360,000 of them, or 2.9 MB. With 100 ms of delay and 2 % loss, somebody who
  joins has all of them after 15 to 17 s, about 25,000 a second (measured twice). The list holds two million, which is five and a half
  such hours.
- **What would double the distance again?** One level more: 180 parts, 5 MB, half a second. The horizon is not the limit any more. Twice
  as *fine* at every distance costs 4 times the parts: 130 MB and 4 times the work.

## Where we are worse
1. **The list of changes is a diary.** Whoever digs and builds at one place a thousand times leaves a thousand changes. It should become
   the state: for each place only the last change. *Cost:* a second way to send, only for those who join.
2. **We draw what mountains hide.** Voxy and Aokana skip it with the depth of the last picture. *Gain here:* at most the 3 to 4 ms for the
   world, and most of that is the light of what is seen. To be measured before it is built.
3. **Four samples are not all.** A wall that is one block wide is gone from 200 m on, unless somebody built it: changes are counted by the
   area that they cover, but the land itself is only asked at four places.

## What only we do
- **Far land straight from the game's description**, without the fine land below it ever having been made. Better, measured: 49 km
  stand 4.8 to 6.8 s after the start with nothing on the disk, where Distant Horizons makes the whole land first. Worse: it knows only its samples.
- **Rays for light hit exactly the faces that are drawn**, up to the horizon, in the same 33 MB. Others light far land without
  bounced light. Believed to be better: a far cliff is dark below and the sea mirrors the range. Not compared.
- **One list of changes** for the server, all players, crashes and new code. Simpler, which is no measurement.

## What was changed after this comparison
1. A far column asks at four places. Its height is the one that at least half of it reaches, its colour the mean of the four tops.
   Making far parts takes three to four times as long: 12 to 17 ms each instead of 2 to 4.5.
2. A step that is not higher than its column is wide is a slope, so its side shows what lies on top.
3. Far columns know the slope of the land around them and are lit by it, more with each level.
4. A change takes 8 bytes instead of 9, and whoever joins gets them in order as fast as the connection carries them.
