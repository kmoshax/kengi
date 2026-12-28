# Weather: what the best do, and what we take

Read on 2026-12-26. **[W]** read whole, **[P]** read in part, **[S]** seen only as the result of a search, **[M]** from memory, because the paper
was not opened. Times are those of the authors, on their machines. Ours are from an RTX 4050 Laptop at 1920x1080.

One demand decides more than all others: **a match has one weather, and it must not cost the network anything**. So a game only says when the
weather turns and into what. Everything between follows from the clock, on every computer alike, and what falls has no memory at all.

## What falls

| Method | Who, when | Gives | Costs | Take it? |
|---|---|---|---|---|
| Four layers of painted rain on a shape around the camera, each with its own depth | [Lagarde, Remember Me 2012](https://seblagarde.wordpress.com/2012/12/27/water-drop-2a-dynamic-rain-and-its-effects/) [W], after Tatarchuk, ATI 2006 [S] | dense rain for the price of one picture | about 1.7 ms on a PS3 at 720p | no: painted streaks do not pass behind a lamp post, and a quick turn shows the shape |
| **Drops in boxes around the eye that repeat, without any memory** | common, as in the talks collected by [fxguide 2013](https://www.fxguide.com/?p=42356) [W] | true depth, any wind, nothing to update | one small triangle pair for each drop | **yes**: three boxes of 8, 24 and 72 m with 8192 drops each |
| Streaks that shake as real drops do | Garg and Nayar 2006 [S] | sparkle near a lamp | a library of pictures | no: ours are lit by the probes and lamps around them, which is most of it |
| Speed and number of drops from how hard it rains | Marshall and Palmer 1948 [M], Atlas 1973 [M]; Lagarde gives 3 m/s for 1 mm and 9 m/s for more than 4 mm [W] | drizzle that hangs in the air, storms that beat down | nothing | yes |

What falls is drawn into a picture of its own and put in after pictures have been gathered over time. Otherwise that gathering takes every
drop for noise and wipes it away: a drop is nowhere twice.

## What stays dry

| Method | Who, when | Gives | Costs | Take it? |
|---|---|---|---|---|
| Boxes placed by hand where it must not rain | the usual way [W, fxguide] | exact | somebody's days, for every map | no: nobody marks our maps |
| **A map of heights seen from where the rain comes** | Lagarde: 256x256 for 20 m [W] | roofs, trees, bridges and doors by themselves | 0.2 to 0.3 ms on a PS3 | **yes**, as two more shadow maps: 20 m around the eye every 4th picture, and 200 m every 32nd |
| Splashes at places taken from that map | Lagarde [W] | they lie on tables, cars and stairs | 0.3 ms on a PS3 | yes |

A shelter has no sharp edge, because the wind turns. Four looks around each place, up to half a metre away, make it end slowly. For the same
reason the ground beside a wall gets wet: over a longer time rain comes nearly straight down, even when each single drop flies far aside.

## What gets wet

| Method | Who, when | Gives | Costs | Take it? |
|---|---|---|---|---|
| Wet things are darker, and more so the more they draw in; they are smoother | [Lagarde, Water drop 3b](https://seblagarde.wordpress.com/2013/04/14/water-drop-3b-physically-based-wet-surfaces/) [W] | the look of wet stone against wet metal | nothing | the idea, yes |
| **Why they are darker**: light is thrown back into the ground by the film above it, about every second time | Lekner and Dorf 1988 [M] | the right darkness for each colour, and stronger colours | one division | **yes**, instead of a factor by feeling |
| Puddles painted by hand into the ground | Lagarde [W] | puddles where an artist wants them | a layer in every map | no |
| **Puddles in hollows of the ground that the map of heights shows** | ours | water stands beside a kerb and never on a slope | four reads of that map | **yes**, and small hollows by noise, because no map is as uneven as a street |
| Rings of drops, from a picture with four layers | Lagarde [W] | rings that overlap | 0.15 ms on a PS3 | the same without a picture, also on lakes |
| Mirrors from pictures taken before, bent to the shape of the street | Lagarde [W] | wet streets on old machines | much work by hand | no: **a ray for each place where one would see it** |

The skin of water on flat stones mirrors too, more roughly than a puddle. Without it a street looked like dark dry stone. A ray is sent
only where more than a fiftieth (puddles) or a sixteenth (stones) of the light would come from it.

## Snow

| Method | Who, when | Gives | Costs | Take it? |
|---|---|---|---|---|
| White on what looks up | Company of Heroes 2, 2013 [S] | snow at once on every map | nothing | yes, with the map of heights for shelter, and torn edges |
| Heaps that keep footprints | Batman: Arkham Origins, Barré-Brisebois 2014 [S]; Rise of the Tomb Raider [S] | the best there is | a map of heights that changes | later, if a game wants deep snow |

Two things made it look like snow and not like gray paint. White ground throws light back to the clouds, which throw it down again, so all
gets up to 1.8 times as bright. And whoever takes pictures of snow gives it about one step more light than the camera proposes.

## The sky

A closed cover is three times as bright above as at the horizon, on whatever side the sun is (Moon and Spencer 1942 [M]). It lets through
about a fifth of the sun, and some of what is left in the sky when the sun is gone. Without the second part a rainy dusk was entirely black,
which `check` found by itself.

## Sand

What was found about the khamsin is news and advice for travellers, not measurements: the sky turns yellow to copper, and one sees less than
500 m, in bad ones less than 100 m ([Ahram Online](https://english.ahram.org.eg/NewsContent/1/2/545393/Egypt/Society/Egypt-issues-weather-alert-as-powerful-khamsin-sto.aspx),
[The National](https://www.thenationalnews.com/news/mena/2025/04/30/dust-storm-sweeps-through-cairo-forcing-school-shutdowns/)). So how thick
and what color it is was chosen by eye until pictures looked right, and nobody should take the numbers for knowledge.

- It is mist that is nearly as bright everywhere, because light comes through it from all sides. Clouds and the color of the sky are gone.
- Under a roof it begins only some metres away, or every room would be full of it.
- An even mist stands still. Clouds of sand that are blown through the street are what makes it a storm.

## What it costs

| View in a street | fair | storm | blizzard |
|---|---|---|---|
| along wet stones | 6.2 ms | 8.9 ms | 6.6 ms |
| from above | 7.4 ms | 8.4 ms | 7.8 ms |

As long as nothing falls and nothing is wet or white, all of it is left out. Most of a storm's price is what the street mirrors.

## Not there yet

- Water does not run down walls or drip from roofs and gutters, and nothing splashes under feet.
- Snow has no depth and keeps no footprints. Trees keep their summer leaves.
- No lightning, and no shadows of single clouds on the ground.
- Wind moves rain and is heard in a sandstorm, but plants do not know it yet.
