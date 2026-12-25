# Sound: what the best do, and what we build

Studied 2026-12-25. **[W]** I read the source whole, **[P]** in part, **[S]** second hand: a page about it, slides of a student, or a summary that a
small model made of the page for me. **[M]** from memory. **[I]** my conclusion. Nothing was copied.

## 1. Decisions

1. **The room is asked with rays, not marked by hand.** Rays go out from the ear, as in Schissler 2018, bounce, and write down when, from where and how loud
   the sound comes back, in three bands. One such answer serves everything that is heard near the ear.
2. **That answer is folded with the sound (convolution), not imitated by a reverberator.** A field and a street do not fade evenly, and a reverberator can only do that.
   We have one ear and few loud sounds, so one convolution in four channels (all directions) is enough, and turning the head costs nothing.
3. **Each sound has its own ways to the ear:** straight, bent round a corner, through the wall, and the strongest echoes from flat walls. Every way has a delay, a
   direction and three loudnesses. A way is only a second place where the same bytes are read, so it is cheap.
4. **Loudness is written in the decibels of the real world.** A window like that of Battlefield (HDR audio) decides what of it reaches the speakers: loud things
   move it up, and it comes down slowly. What lies far below it is not mixed. A limiter that looks ahead has the last word.
5. **The head is a small model** (Brown and Duda 1997): the far ear hears later and duller, the outer ear adds five short echoes that change with height.
6. **A game says what is heard as it says what is seen:** in every picture, "this began 0.02 s ago, here". The engine knows it by who said it, what it is and when it began, and
   starts it once. So prediction, correction, loss and a crash of the game need no code at all.
7. **Bangs are built from physics, and recordings may lie over them.** The room gives them their tail, so a shot has no tail of its own.
8. **Three threads:** the game's picture says what there is, one thread sends rays, one mixes. They hand things over in rings without locks.

## 2. Methods

| Method | Who, link | What it gives | Take it? |
|---|---|---|---|
| Rays from the ear, answer at 100 Hz | [Schissler, Manocha 2018](https://arxiv.org/abs/1803.00430) [P] | 50 rays a frame are enough, as the answer is smoothed over 1 to 3 s; error of the fading time 5 to 10 % | **Yes**, the base |
| Listener's rays joined with many sources | [Schissler, Manocha 2016](https://gamma.cs.unc.edu/MULTISOURCE/paper.pdf) [P] | cost hardly grows with sources, far ones are put together | Yes: one set of rays, each source is only joined to its hits |
| Rays from both ends | [Cao and others 2016](https://history.siggraph.org/?p=210573), by [slides](https://sgga.kaist.ac.kr/~sungeui/ICG_F18/Students/) [S] | 2.5 to 58 times quicker for the same noise, but cost grows with each source | Only its idea of keeping hits. Needed where source and ear are in different rooms |
| Waves worked out before, kept as four numbers | [Raghuvanshi, Snyder 2014](https://microsoft.com/en-us/research/wp-content/uploads/2016/07/ParametricWaveField.pdf) [P] | loudness of the first 5 ms and of the next 200 ms, two fading times, also round corners. Hours of work and 100 MB for a level | No: levels change here, and blocks are dug. The four numbers are what we compare rooms by |
| Steam Audio (Apache) | [guide](https://valvesoftware.github.io/steam-audio/doc/capi/guide.html) [S] | straight sound with three bands, part hidden, part through; echoes by convolution or four numbers; ways by probes placed before | As a map of what belongs together. No code: a large library for what we need little of |
| Ways through marked nodes | [Rainbow Six Siege, Dion](https://www.gamedeveloper.com/design/game-design-deep-dive-dynamic-audio-in-destructible-levels-in-i-rainbow-six-siege-i-) [S] | the cheapest way by length, bends and what is broken; the sound is placed where that way ends | Its idea: a sound round a corner comes **from the corner**. Nodes no: our rays find the free places themselves |
| What counts most | [Overwatch 2016, talk](https://www.pcgamer.com/au/how-overwatch-uses-sound-to-pinpoint-threats-you-cant-see/) [S] | who aims at you is louder; "the loudest wins" was not good enough for them | The game can say how much a sound matters, in decibels |
| Loudness window | [Frostbite 2008/09](https://www.slideshare.net/slideshow/adaptive-mixing-in-frostbite/3128152) [S], [Wwise](https://designingsound.org/2013/06/21/finding-your-way-with-high-dynamic-range-audio-in-wwise/) [S] | mixes itself, and says at once which voices nobody hears. Pumps when it moves too fast | **Yes**. It follows the sound's own course, not its first peak |
| Hidden by louder ones | Tsingos and others 2004 [S, in the paper of 2016] | drops voices under others | The window does it. Bands later, if a match asks for it |
| Model of the head | [Brown, Duda 1997](https://escholarship.org/uc/item/0d117850) [W] | error of height 23° instead of 12° with one's own measured ears; five taps and one filter | **Yes**. Measured ears need files, and fit nobody exactly either |
| Bending round an edge | Maekawa, Kurze and Anderson: `10 log(3 + 20 N)`, by [MDPI](https://www.mdpi.com/2079-3197/9/12/129/html) [S] | loudness from the detour alone, for each band | **Yes** |
| Air | ISO 9613-1 [M] | far things are dull: about 5 dB on 1 km at 1 kHz, 100 at 8 kHz | Yes |
| Feedback delay network | [Smith, CCRMA](https://ccrma.stanford.edu/~jos/pasp05/FDN_Reverberation.html) [S] | cheap even fading | No, see decision 2 |
| Rules for the mixing thread | [Bencina 2011, by Appelt](https://danielappelt.github.io/talk-real-time-audio-programming) [S] | no memory, no locks, no files, no calls that wait | **Yes** |
| Steps | [Nordahl, Serafin, Turchet 2010](https://vbn.aau.dk/ws/files/40509677/NORDAHL_IEEE_VR_2010.pdf) [P], after Cook's PhISM | hard floors: a blow on something that rings; gravel, sand and leaves: many grains at random | Yes, for steps, hits and clothes |

## 3. What a shot is

From measurements by Maher: [2006](https://fdn.montana.edu/rmaher/publications/maher_aac_0406.pdf) [W], [2011](https://nios.montana.edu/rmaher/publications/maher_aes_1011_8494.pdf) [P],
[2015](https://nios.montana.edu/rmaher/publications/maher_aes_1015_9471.pdf) [P], [report 2016](https://www.ojp.gov/pdffiles1/nij/grants/251608.pdf) [P].

- **The blast** lasts less than 3 ms, and pistols 0.5 to 1.5. A .308 at 3 m in front gives about 3500 Pa (165 dB), and up to 20 dB less behind the gun. Everything after that is the
  place: "analyses treating gunshot audio on the time scale of hundreds of milliseconds will inherently contain predominantly reflected sound".
  So a shot that sounds the same in a cellar and in a field is wrong by nature, and no recording can repair it.
- **The crack** of a bullet faster than sound is an N of less than 0.2 ms. It leaves the bullet's way at an angle, `cos a = c / v`, and arrives before the blast: at 100 m by about 0.17 s.
  Its peak is `0.53 p0 (M² - 1)^(1/8) d / (b^(3/4) l^(1/4))` with `b` how far it misses you (Whitham, in [Flamme, Murphy 2019](https://stacks.cdc.gov/view/cdc/217132/cdc_217132_DS1.pdf) [P]). For a
  Garand's bullet that misses by 1 m this is 156 dB, louder than the gun itself from about 10 m on. **Only who is nearly hit hears it, so it is the best warning there is** [I].
- Kinds of bullets: Garand, Kar98, BAR and MP44 crack, and the pistol rounds of Colt, Thompson, MP40 and P38 do not, or hardly.

What players call a good gun is not this alone. I measured the original's 41 recordings of guns: they are **44.1 kHz and 16 bit, not 22**, and full up to 20 kHz (only the steps end at
11 kHz). Their peak is just 9 to 13 dB above their average, half of the energy comes after 35 to 170 ms, and all octaves from 63 Hz to 8 kHz are within 8 dB of each other.
A real blast alone is about 30 dB above its average over half a second [I, calculated]. So a good gun in a game is a blast **pressed together until its tail is heard**, as an ear or a tape does it. We get this from decision 4 and from
the room, and can compare with those numbers [I]. Whether it also pleases, only ears can say.

## 4. Where we are worse than the best

- **Low notes bend and hum, rays do not know that.** A cellar has notes of its own below 100 Hz, and Project Acoustics has them. Cost to repair: a simulation of waves for each level. Not now.
- **One answer for the ear, not one for each source.** Somebody who shoots in a far cellar is heard through our own street, only duller and quieter. Schissler has an answer for each source, at 0.5 ms each.
- **One head for everybody.** Those who know measured ears hear the difference above and below. Left, right, early and late are as good.
- **Built sounds of cloth, voices and complicated machines** are worse than recordings. For these the recordings stay the better part.
- **Nobody has listened yet.** All I can do is measure. Everything about taste stands on numbers taken from sounds that people like.

## 5. What we do that I found nowhere [I]

- A sound is told like a picture and not as an event, so a game over a network has no event to lose, to repeat or to take back.
- `check` hears a match without a sound card and says what is wrong: clipping, clicks, silence, sounds that never end, and how long it takes from the key to the first sample.

## 6. What to spend

One of 12 threads at 5 % is 50 ms of work in each second. Convolution: four channels, 2 s, blocks of 512: about 220 million steps a second, 10 ms. Ways: at most 96 at once, each with two ears:
20 ms. Rays: 64 at a time with 12 bounces, four times a second, at 1.5 µs each: 10 ms. These are estimates. `check` prints what it really is.
