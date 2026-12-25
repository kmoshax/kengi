# What is on the screen: what the best do, and what we take

Read on 2026-12-25. **[W]** read whole, **[P]** read in part, **[S]** second hand, from somebody who describes it, **[M]** from memory, not opened.
Times are those of the authors, on their cards. Ours are to be measured on an RTX 4050 Laptop at 1920x1080, where everything on the screen may
cost 0.3 ms.

Two demands decide more than all others: **no letter may appear late**, in any language and at any size, and **nothing may take memory while playing**.

## Letters

| Method | Who, when | Gives | Costs | Take it? |
|---|---|---|---|---|
| Pictures of letters in one large picture | the usual way [M] | the quickest to draw | 0.026 ms for 2 million pixels full of text on a GTX 1060, as Lengyel measured. Each size needs its own, and a new letter has to be made while playing | no: late letters, and blurred while they grow |
| Distance to the edge in a small picture | [Green, Valve 2007](https://cdn.akamai.steamstatic.com/apps/valve/2007/SIGGRAPH2007_AlphaTestedMagnification.pdf) [W] | sharp when large, outlines, glow and shadows from the same number | one read for each pixel. Corners become round: Valve liked that for signs | no for letters. The idea, yes: our shapes are distances worked out in the shader |
| The same in three channels | [Chlumský, Sloup, Šimeček 2018](https://dcgi.fel.cvut.cz/wp-content/wpallimport-dist/publications/pdf/publications-2018-sloup-cgf-msdf-paper.pdf) [P: rendering, results, limits] | sharp corners | 12 to 56 % slower than one channel. Its own limits: the repair of mistakes "is not perfect", thin strokes break at low resolution | no: a program that makes the pictures beforehand, for 1706 letters of our Arabic font alone, and thin joins are just what Arabic has |
| **Straight from the curves** | [Lengyel 2017](https://jcgt.org/published/0006/02/02/) [W], [ten years later, 2026](https://terathon.com/blog/decade-slug.html) [W], [his shaders](https://github.com/EricLengyel/Slug) [W: pixel shader] | exact at every size and angle, provably without sparkles | 1.1 ms where pictures of letters take 0.026 ms, if 2 million pixels are full of Arial. 1.3 ms with Centaur | **yes** |

**The patent is free.** Lengyel, 17 March 2026: "I am permanently and irrevocably dedicating the Slug patent to the public domain." The disclaimer for US 10,373,352
is filed. His shaders are MIT. We write our own from the paper and name it.

Why the slowest one is right for us: the 1.1 ms are for a screen full of text. Letters on ours cover 2 to 5 % of it, so about 0.05 ms are expected. For that every
letter of every font lies on the card from the first picture on. There is no store that fills up, nothing to make while playing, and one letter costs
the same whether it stands still or flies at the eye. What changed since the paper, and we take: no split bands, no supersampling, and
the rectangle around a letter grows by half a pixel in the vertex shader.

A second gift: the same shader draws **any outline**. The shape of a cartridge or of a gun is a letter that a game writes itself, so we need no
pictures at all.

**Weight.** Mixing in the numbers of the screen makes light letters on dark ground too thin, and dark ones too heavy ([Skia](https://docs.skia.org/docs/dev/design/raster_tragedy/) [P]).
Mixing in amounts of light is right, and the card does it for nothing when the finished picture is seen as sRGB. We do that. Skia warns that small
dark text then looks weak: ours is light, and never below 14 pixels.

## From text to letters

What the fonts on this machine really ask for, counted from their tables: *Open Sans Condensed* needs single letters replaced and marks put on letters. *IBM Plex Sans
Arabic* needs forms for the beginning, middle and end of a word, joined letters such as لا, choices that depend on neighbours, pairs moved together, and
marks on letters, on joined letters and on marks. That is 3 of the 8 kinds of replacing in OpenType, and 4 of the 9 kinds of placing.

| Way | Size | Verdict |
|---|---|---|
| HarfBuzz [M] | everything there is, over 100,000 lines of C++ | the measure for right and wrong. Installed here, so ours can be compared with it letter by letter |
| [kb_text_shape](https://github.com/JimmyLefevre/kb) [P: head and end] | one C file of 34,000 lines, a large part of them tables. "NO SECURITY GUARANTEE" for fonts | every living script. The way out if somebody wants Hindi |
| Forms from Unicode's old table of Arabic shapes [S: HarfBuzz's fallback] | 100 lines | marks float in the wrong place, and new fonts do not have those shapes |
| **Our own: the rules that our fonts use, in Microsoft's order** ([Arabic](https://learn.microsoft.com/en-us/typography/script-development/arabic) [P], [GSUB](https://learn.microsoft.com/en-us/typography/opentype/spec/gsub) [P]) | about 500 lines of Zig are expected | **yes**. A font that wants a rule which we do not know is reported when it is read, not guessed |

Direction: [UAX 9](https://www.unicode.org/reports/tr9/) [P] without the invisible marks that embed one direction in another. Names, numbers and
sentences come out right. A text goes from right to left when its first strong letter does.

## Shapes

Boxes with round corners, lines that become thinner, rings and arcs are distances with an exact formula ([Quilez](https://iquilezles.org/articles/distfunctions2d/) [P]). The
edge is as soft as the game says, from one pixel to a shadow. A soft shadow of a round box has no closed formula ([Wallace](https://madebyevan.com/shaders/fast-rounded-rectangle-shadows/) [W]
takes 4 samples). A smooth step over the distance looks the same at our sizes [M], so no samples.

All of it, letters too, is one list and **one draw call**: a rectangle for each thing, and the pixel shader asks what it is. The order of the list is the order on the screen.
Colours are multiplied by how much they hide, so something that only shines goes into the same call.

## What helps somebody who plays

| Question | Source | What it says | What we do |
|---|---|---|---|
| Where to show ammunition | [Peacocke, Teather, Carette, MacKenzie 2018](https://www.yorku.ca/mack/ec2018.html) [P: all four results] | a number at the gun, near the middle, beat all others: people loaded in time | rounds in the lower right corner, as main wants them. The **last three** also come up beside the aim, where the eye is |
| How to show health | the same | numbers were best for judging "below 20 %", bars worst, blood on the screen was disliked | a number, and only when it is not full. The world loses colour, but that never says it alone |
| **Is a compass good?** | the same | **no, as a guide through a maze**: 42 % did not arrive, the worst of all six. It tells no distance and no way | the compass answers *which way*, never *how to get there*. The original gave the distance too: two small balls on the ring that come together ([Ludo](https://www.ludo.guide/guide/medal-of-honor-allied-assault/compass) [S], and [M]). We take that |
| Must a display belong to the world? | [Fagerholt, Lorentzon 2009](https://publications.lib.chalmers.se/records/fulltext/111921.pdf) [P: chapter 10] | no. "A fully diegetic user interface is not automatically more immersive." Signs over the picture carry detail, filters carry feeling | exact things as signs, feelings through the picture itself: colour, blur, dark edges |
| Marks for hits | [PC Gamer](https://www.pcgamer.com/games/fps/hit-markers-are-an-fps-crutch/) [W], an opinion | right among people over a network, but a crutch where the body itself should answer | small and short. If the marks are needed to know that one has hit, blood and movement are too weak |
| Who cannot tell colours apart | [Game accessibility guidelines](https://gameaccessibilityguidelines.com/full-list/) [P] | nothing by colour alone, high contrast, and what one hears also to be seen | friend and enemy differ in shape, a shot is an arc and a noise is a dot |

## Movement and waiting

- **Springs with an exact answer** for any time that passed ([Holden 2021](https://theorangeduck.com/page/spring-roll-call) [P: the damped and the critical spring]), so 40 pictures a second look like 240. They are said by the time
  in which half of the way is gone. The usual `x += (goal - x) * 0.1` is another movement on every computer.
- **0.1 s feels immediate, 1 s keeps the thought, after 10 s people leave** ([Nielsen 1993](https://www.nngroup.com/articles/response-times-3-important-limits/) [P]). So: a window with something in it within 0.2 s. Between 1 and 10 s a moving
  sign is enough and a jumping number disturbs. Ours moves by a spring toward how much is really done, and never back.
- Unigine and Unreal show a first screen of their own, then one of the game ([S], their manuals and forums). Better: the game draws from the first picture on, because its program
  starts in a few milliseconds and the letters need no world.

## Decisions

1. Letters from their curves, all on the card from the start. Our own shader after Lengyel 2017 and 2026. No pictures of letters anywhere.
2. Our own small shaping for what the fonts here use, compared with HarfBuzz on thousands of words outside of the repository.
3. One list of flat things, one draw call, mixed as light, drawn over the finished picture and at the size of the window, whatever size the world is drawn at.
4. A new package `outlines` (fonts, curves, shaping), a library `screen` for games. Neither knows buttons, layout, games or browsers.
5. A game keeps what belongs to one screen in an `overlay`: it lives on one computer, is never sent, and runs with the pictures. The springs are in there.
6. What happens to the whole picture is four numbers: exposure, blur, colour, dark edges. A fade and a flash are both exposure, so they go through the film like real light.
7. The marks for aiming leave the engine's shader and become the game's own.
8. Loading: the window, the letters and the game's program first, everything else beside them on another thread.
9. Fonts now: Open Sans Condensed and IBM Plex Sans Arabic, both OFL and installed. **Better, and to be asked for: Barlow Condensed** (OFL, 9 weights, about 100 kB each [M]),
   drawn after road signs and number plates. That is nearer to dials and crates than Open Sans, which everybody knows from web pages.

## Where we would be worse than the best

- Scripts of India and Southeast Asia do not join, and Chinese or Japanese need a font of 10 MB and more. HarfBuzz and kb_text_shape can do both.
- Text smaller than about 12 pixels: no fitting to pixels, so a system font with hints is sharper there.
- Letters of several colours (emoji) are missing. Lengyel draws them as layers, and our list could do it.
- A page full of text costs about 40 times what pictures of letters cost. That is right for a game and wrong for an editor of code.
- No layout, no selection, no line breaking yet except at spaces. The study does not claim more.

## What nobody else seems to do, and is only believed

That signs drawn by the game's own program, from outlines written in the game's own language, are quicker to change than any editor: one save, and the
new needle swings in the running match. To be measured, as the time from saving to seeing.
