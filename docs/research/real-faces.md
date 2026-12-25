# Real faces: what the best do, and what we take

Read on 2026-12-25. **[W]** read whole, **[P]** read in part, **[S]** only a summary, a search result or somebody else's words about it, **[M]** from memory, not
opened. Times are those of the authors, on their cards. Ours are from an RTX 4050 Laptop (6 GB) at 1920x1080. "Guess" is my own sum.

## What a face needs, by distance

A head is 24 cm high. With our lens (1.2 rad) that is so many pixels, and nobody but the engine has to know it:

| | Head | What is seen at all | So the engine draws |
|---|---|---|---|
| film, 0.6 m, 50 mm lens | 900 px | pores, veins, single lashes, the wet rim | everything |
| 1 m | 190 px | iris and spark, brows, shade of nose and lids, single locks. **Not pores**: one pixel is 1.3 mm | everything, pores only as roughness |
| 5 m | 38 px | the shape of the hair, dark eye sockets, white of the eyes, a mouth that moves | a tenth of the hairs, thicker; no lashes, tears, down |
| 50 m | 4 px | a light spot under a dark one | colour of skin and hair on few triangles, no shapes of the face |

**Who chooses:** the engine, for each person, by the pixels of the head. A game says nothing. We do this for pores and lines only; the whole head of
54,000 triangles is still drawn at 50 m. That is our largest waste. And it turns my order round: hair, shade and movement come before pores.

## Skin

| Method | Who, when | Gives | Costs | Have it? Take it? |
|---|---|---|---|---|
| Blur the light in the picture of the skin, six times | d'Eon and Luebke 2007 [S, through the next two] | the reference | "too expensive for games" (Golubev) | no |
| Blur it on the screen, two passes | [Jimenez and others 2015](https://graphics.unizar.es/papers/Separable-Subsurface-Scattering.pdf) [P] | red edges of shade, soft pores | 0.49 ms on an HD 7970, 7 samples; light must lie apart from colour and shine | later, see below |
| The same with Burley's measured curve | [Golubev 2018](https://advances.realtimerendering.com/s2018/Efficient%20screen%20space%20subsurface%20scattering%20Siggraph%202018.pdf) [P] | sharper than the one above, one number to set | 1.16 ms on a PS4, 21 samples, noise that must be gathered over time | the curve to take when we blur |
| **Count it out by how strongly the place bends** | Penner 2011 [S, through Jimenez 2015] | red into the dark side of nose and ears | nothing extra | **have it**; keeps no red at the edge of a cast shadow |
| Rays into the skin | [Zhang and d'Eon 2025](https://www.advances.realtimerendering.com/s2025/content/sss-siggraph-2025-advances-published.pdf) [P] | ears and lips that glow, right in thin places | 2.4 ms on an RTX 5090, with everything else path traced | no, not on this card |
| **Two layers of shine, 85 to 15** | [Jimenez and von der Pahlen 2013](https://www.iryoku.com/downloads/Next-Generation-Character-Rendering-v6.pptx) [P: all words, not the films] | no more plastic | two instructions for each light | have it, with other numbers; take theirs |
| **Pores that turn into roughness far away** | the same | faces do not look sweaty from afar | nothing | **missing: ours only fade out. Take it** |
| **Shade that is red, because skin lights skin** | the same: `pow(open, 1 - (0.4, 0.15, 0.13))`; [Jimenez and others 2016](https://www.activision.com/cdn/research/Practical_Real_Time_Strategies_for_Accurate_Indirect_Occlusion_NEW%20VERSION_COLOR.pdf) [P] | eye sockets that are not grey | nothing | half: the sky's light has it, **light that the sunlit cheek throws into the socket is missing. Take it** |
| Folds that come with an expression, by how far skin is pulled or pressed | the same 2013; [Nagano and others 2015](https://vgl.ict.usc.edu/Research/SkinStretch) [S] | brows and smiles that crease | three sets of pictures | take the idea: the pull can be measured in the shader, from the place at rest and now |

**Which way suits us?** Counting by the bend. It needs no second picture, works with probes, with four samples a pixel and in any order. Golubev says plainly that
with soft shade the red edges are "very subtle", and Jimenez that the blur is "not essential" far away, in soft light and on smooth skin. It matters in hard light,
close up, and where eye and skin meet. When the thin picture of `light.md` stands and gathers over time, the blur costs about 0.2 ms here (guess, by the pixels of
one close face). For that day the shader already keeps light, colour and shine apart. Until then I would not build it.

## Eyes

| Method | Who, when | Gives | Costs | Have it? Take it? |
|---|---|---|---|---|
| **Bend the look at the cornea, onto a deeper iris** | Jimenez 2013 [P] | no "cow-like" stare | a few lines | have it |
| **White, iris and a soft border between both, as two layers** | the same | the dark ring goes away from the side, as in life | nothing | have the border; the ring is painted, make it come from the light |
| Light bent too, kept in a table | the same | a bright spot in the iris across from the lamp | a table of 128 pictures | have a formula instead (`gathered`), only believed to be right |
| **Lids and lashes keep the surroundings away from the mirror, moving with the look** | the same | the eye sits in the face | nothing | half: shade yes, **mirror no. Take it** |
| **Waves on the white, a still mirror on the cornea** | the same, from photographs | wet and not glass | noise that skin has too | **missing. Take it** |
| White softened by wrapped light | the same | no hard terminator | nothing | have it |
| Eyes measured | [Bérard and others 2014](https://la.disneyresearch.com/wp-content/uploads/High-Quality-Capture-of-Eyes-Pub-Paper.pdf) [P] | the ball is no ball (about 12.5 mm), every iris opens in its own way | six cameras | only the numbers |

**The stare has a number.** A cornea is [11.7 mm](https://pubmed.ncbi.nlm.nih.gov/15778595) wide in 390 people [S], ours is 14.4. From the middle of the pupil to the upper lid it is
[3.5 mm](https://pmc.ncbi.nlm.nih.gov/articles/PMC10371930) in 380 people, to the lower one 5.2 [P]; other sources say 4 to 4.5 above [S]. With a cornea of 11.7 the upper lid covers 1.3 to 2.3 mm, the lower
one half a millimetre.

## Hair

| Method | Who, when | Gives | Costs | Have it? Take it? |
|---|---|---|---|---|
| Cards with painted locks | [Scheuermann 2004](https://web.engr.oregonstate.edu/~mjb/cs519/Projects/Papers/HairRendering.pdf) [P] | cheap, works everywhere | an artist for each haircut, sorting | no: nobody here paints cards |
| **Its light: two shifted bands, the second coloured** | the same, after Marschner 2003 [S] | hair and not wire | nothing | have it; takes too much light at flat angles (Kulikov) |
| **Single strands, all of them** | [Tafuri, Frostbite 2019](https://www.advances.realtimerendering.com/s2019/hair_presentation_final.pdf) [P] | no cards, thinner by leaving some out | PS4, 900p: 10,000 long ones 4.5 ms, 15,000 short ones 1.9 ms | **yes** |
| **The same in a finished game** | [Kulikov, Indiana Jones 2025](https://advances.realtimerendering.com/s2025/index.html) [P] | 65,000 at most for a head, strewn at random so that the end of the list can be left out; 2 million pieces for all | Xbox Series X: 1.9 ms with movement; own rasterizer in compute | the list, the limit; not the rasterizer |
| Strands made on the card from a rough cage | [Bhokare and others 2024](https://www.cemyuksel.com/research/hairmesh_rendering/) [P] | 100 heads of 100,000, a haircut in 20 KB | 2 ms on an RTX 4090, 8 samples a pixel | **next**, when people need many haircuts |
| The same with an own rasterizer | [Lipp and others 2026](https://arxiv.org/abs/2607.04230) [P] | one sample looks like four to eight | 3.4 ms near, 0.4 far on an RTX 5080 | no: too much for one head on this card |
| Many far strands as one thick one with its own light | [Huang and others](https://arxiv.org/abs/2405.10565) [P] | far heads 13 times cheaper | 0.1 ms steady, RTX 3090 | the thought, not the maths |

**Strips or strands?** Strands, each drawn as a strip that faces the eye, near and far: what I have for brows and lashes, grown to a scalp. One way for all distances:
16,000 at 1 m, 1,600 at 5 m and thicker by as much, none at 50 m, where the scalp itself is hair-coloured. 16,000 strands of 8 pieces are 256,000 triangles; by Frostbite's times I guess
1 ms near on this card. Four samples a pixel keep them whole today. If `light` goes to one sample over time, hair is what suffers first, and must be asked about.

## Speech

| Method | Who, when | Gives | Costs | Have it? Take it? |
|---|---|---|---|---|
| **Rules from the study of speech** | [JALI, Edwards and others 2016](https://dgp.toronto.edu/~elf/JALISIG16.pdf) [P] | from text, any language with a list of sounds | nothing | **yes, the rules**: m b p close, f v touch teeth, s sh narrow the jaw; o u w begin early and end late; t d n l k leave the lips alone; 120 ms in, 120 ms out |
| Their field of jaw against lip | the same; a US patent is named for it [S] | one dial from mumbling to shouting | | no, until somebody asked a lawyer |
| A network that hears | [Audio2Face-3D, NVIDIA 2025](https://arxiv.org/html/2508.16401v1) [P] | lips and moods from a voice, in the same named shapes as ours | 2.2 ms a step on an RTX 4090, 0.6 GB; library MIT, weights under NVIDIA's open model licence ([list](https://github.com/NVIDIA/Audio2Face-3D)) | when a game has recorded voices: once, beforehand, into a file |

## A network that repaints the face, live

| | Measured by others | Promised | Guess for our card |
|---|---|---|---|
| [DLSS 5](https://developer.nvidia.com/blog/whats-new-for-game-developers-dlss-5-with-3d-guided-neural-rendering-nvidia-ace-updates-and-new-rtx-kit-capabilities) [W], out since September, RTX 50 only | +10.9 ms at 1440p, +26 ms at 4K on an [RTX 5090 Laptop](https://www.notebookcheck.net/Nvidia-DLSS-5-on-an-RTX-5090-laptop-Our-initial-impressions.1387695.0.html) [W]; an RTX 5050 stays under 60 fps at 1080p, 8 GB cards warn of memory [S] | [RTX 40 "once the RTX 50 series is more fully tuned"](https://www.notebookcheck.net/Nvidia-confirms-DLSS-5-is-coming-to-RTX-40-series-GPUs-but-Ada-Lovelace-owners-have-no-release-date-yet.1388828.0.html), no date [W] | 25 ms or more at 1080p, if it fits into 6 GB at all. **No** |
| [RTX Neural Faces](https://developer.nvidia.com/blog/nvidia-rtx-neural-rendering-introduces-next-era-of-ai-powered-graphics-innovation) [W]: a plain face and its pose in, a real one out | nothing | shown in January 2025; I found no library, licence or list of cards | cannot be used |
| [REGEN 2025](https://arxiv.org/html/2508.17061v2) [P], open (BSD): the whole picture | 32 ms at 960x540, 91 at 1080p on an RTX 4090, not tuned | faster when tuned | no |
| One of our own, only for a face of 256 pixels | nothing | | 2 to 4 ms might do. But it needs thousands of real faces that we may use, and weeks of training |

So: not on this card, not this year. What each of them wants is a good plain face, its movement on the screen, and masks. The masks we have. Movement comes with `light`'s plan.

## Whose head

ICT-FaceKit: [MIT](https://github.com/USC-ICT/ICT-FaceKit), for everything; it is what we use. As free: [GNM](https://github.com/google/GNM) and [MHR](https://github.com/facebookresearch/MHR) (Apache 2.0, MHR with a body), MakeHuman (CC0). MetaHuman: open, left alone. All [P].

## Where we are worse than the best, plainly

1. **No hair on the head**, and a whole head at every distance.
2. **Shade on the face is guessed from one cone a point.** Theirs is a shadow map of its own for the face, with a soft edge that widens. Ours has 1.2 cm a texel. Without one, no nose shade is right.
3. **Skin without pictures.** Everybody above starts from scans. Counted-out skin holds at 1 m; at 0.3 m it will not pass for a photograph.
4. **Eyes too large, too bright, without waves.** All of it cheap to repair.

## What we do that none of these does

- **Skin, iris and pores from numbers**, so that a person is a few numbers and no memory. *Believed* good enough from 1 m on; close up it is worse.
- **One file for a head with all shapes, made by our tool in 40 s** from any scanned set. *Measured*, with one set only.

## So the plan, changed by this

1. Light from the face itself into its own shade, their numbers for shine, pores into roughness. Eyes: size, lids, waves, mirror behind the lids.
2. A sharp shadow map for the nearest faces. It is `light`'s ground, so I ask first.
3. **Hair on the scalp, before any more pores.** Fewer strands and simpler heads by the pixels of a head.
4. Speech by JALI's rules, folds by how far the skin is pulled.
5. No network, and no blur, until movement and the thin picture are there.
