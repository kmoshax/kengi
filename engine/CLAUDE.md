# The engine

Every folder is a package. `build.zig` lists them all with the packages each may use, and Zig refuses anything else.

| Package | What |
|---|---|
| `math` | vectors, rotations, noise |
| `input` | what a player presses. What each key means is the game's own affair |
| `shaders` | the core's own Slang shaders, and `layout.zig`: every struct and number that the GPU reads, written once |
| `images` | reads and writes PNG, and packs pictures for the GPU |
| `watch` | collects what looks wrong while a match goes on |
| `hot` | the border around what LLVM compiles into fast parts. The files in it say what is hot. Everything else is compiled in seconds by Zig's own backend |
| `scene` | `.kengi` files |
| `physics` | moves boxes and sends rays through a world, lets bodies fall, push each other and hang together (`Bodies`), and knows who of many is near a place (`Crowd`). It asks each part of the world two questions, `near` and `distance`, and knows none of them |
| `paths` | finds every way on foot through a map by walking it, with its jumps, drops and ladders, and the shortest one between two places |
| `pieces/map` | a map from a file, drawn as triangles, and what the file says to the game: what stops people, and what has a name |
| `pieces/people` | people: their skeleton, faces, hair and clothes, and how they move. `limp.zig` gives whoever nothing holds up to physics |
| `pieces/blocks` | a world of blocks |
| `pieces/marks` | what is left on walls and on the ground. What it looks like is said by the game |
| `vrm` | reads people from `.vrm` files, version 0.x and 1.0, and writes them |
| `tailor` | makes people: skin over a scanned body, cloth that lies on it, hair. The library `dressing` is how kaflang says what they wear |
| `vulkan` | a thin layer over Vulkan, and the window |
| `drawing` | what the renderer and the pieces share. `drawing.zig` says what the renderer asks a piece |
| `renderer` | one picture, from what the bridge holds. `record` in `renderer.zig` is the order. It names no piece |
| `crew` | threads: a `Crew` works in the background for whoever must not wait, and `Together` does many equal jobs at once and comes back when all are done |
| `bridge` | the memory that the engine and the game program share. Large data that changes a little at a time is in its `Ledger` |
| `host` | starts the game program, replaces it when its code changes, and goes back after a crash |
| `network` | the server decides, the client predicts its own player and draws others 6 ticks in the past. Each player is told what has changed in each entity since they last knew it: see `docs/research/network.md` |
| `server` | the side that decides: the match, whoever is connected to it, bots, and what is saved. Knows nothing of pictures and sound |
| `client` | the side that shows a match to one player. Knows nothing of `server`, so a client cannot carry its code. `neighbour.zig` starts a server as a program of its own |
| `levels`, `files` | reads the maps for both sides, and finds files in folders |
| `words`, `memory` | the options on a command line, and memory that notices what was not given back |
| `programs` | `serve` is `kengi-server`, `play` is `kengi`, `check` is `kengi-check` |

A piece is something that many games want and none must have. It has one folder in `pieces/`. `build.zig` has its two packages and its
name in the list `pieces`, and the renderer and the shaders get it from there. In the folder:
- `<piece>.zig` is the package that anybody may use, with a `Share`: what a game says about it, found in the bridge as `pieces.<piece>`.
- `layout.zig` is what its shaders read and whether it `stops_rays`, `rays.slang` where it does (`trace<Piece>`), and `drawing.slang` how
  it looks.
- `drawing.zig` has the `Piece` that the renderer asks.

A game pays only for the pieces that it uses: their code is left out while the pipelines are made.

A game brings its own Slang where a piece asks for it: each file in its folder `marks/` is what one mark looks like, and `import marks`
knows their names. So the shaders are compiled for each game, into `.made/shaders/`. What only one game wants to look like that belongs
there and never into the engine.

A `.kengi` file also has `loose` parts, such as doors, which the game moves and draws as shapes, and `regions` with a name, such as ladders.
A game finds both by their names, in `library/engine/space.kf`.

Two programs run on each side: the engine, and the game. They share the memory in `bridge`, so the game can be replaced while the match goes on.

A server is always a program of its own. `play` starts one beside the window, which only this computer can reach, unless `--port` lets others
in, and which saves and ends when the window closes. `join` starts none. `kengi-server` needs no SDL, no C library and no graphics card, and
`engine/kengi serve <game folder> --to <folder>` puts it with the game and its maps into a folder that runs on any Linux. Only `check` has
both sides in one program, so that the same command always gives the same match. At its end somebody joins the real server for a moment.

`library/` is what games written in kaflang can import: `engine`, `people`, `blocks`, `physics`, `paths` and others, each in its folder. Each has `.kf` files, which say what there is,
and a Zig file for what is `native`. `library/engine/native/match.zig` is where a game program begins, and `written.zig` makes the numbers
that go to other computers and to the next program. What a player's computer knows, and how old that is, stands in `bridge/rows.zig`. A
library that puts something into the world has a `PartOfWorld`: see `native/walls.zig`.
What it remembers from tick to tick is its `Memory`, which goes to the next program with the world, so nothing that affects the match may
be remembered anywhere else.

`library/weather` lets it rain and snow. A game only says when the weather turns and into what. All between follows from the clock, so nothing
is sent. Roofs are found by two more shadow maps, seen from where the rain comes: see `docs/research/weather.md`.

`library/physics` moves every entity that has a `Body`, on the server and after all updates. What the entity holds is the truth, so it
is sent, glides and survives a crash like everything else, and what lies still costs no bytes. Whoever plays bumps into things where they
see them, because the server and the client both ask the world of that tick (`worldAt` and `worldSeenAt` in `native/match.zig`).

`library/settings` holds what everybody chooses for themselves: a game writes `settings Choices { mouse = 1.0 }`, and what changes in it is
kept in `~/.local/share/kengi/<game>/`. In each picture the game says what follows from it: the speed of the mouse, the volume, and which
key stands for which. A menu asks `takeHands()`, so that nothing it is told reaches the match. What a picture asks of the engine in this
way stands in `bridge/wishes.zig`.

`library/matches` lets a game have a menu before the match: it asks `hasMatch`, starts one on any level of this computer, joins one on
another, or only watches. The program of the window goes on while matches come and go, and `play --title` begins with that menu. Maps
that belong to the player lie in `~/.local/share/kengi/<game>/levels`. What the menu asks for stands in `bridge/matches.zig`.
What a match is about is a word of the game: `--rules <word>` or `startMatch(rules: ...)` gives it to the server, and the game asks for
`wantedRules`.

What is chosen over the picture and concerns the match goes to the server with `say(...)`: any value of the game, such as a case of an
enum. The entity of that player gets it in its update with `input.said(orElse: ...)`. A menu that needs one key, and lets everything
else through, takes that one with `takeKey`.

`--save <name>` keeps a match, for `play` and `serve`: every 20 seconds and when the window closes. The next time it goes on from there. Whoever was
in it finds their place again. At the end of each `check` the match is saved, and a second program has to play the next 120 ticks the
same way, so what is forgotten while saving shows at once.

## Working on it
- `engine/kengi play|serve|join|check|tour|build <game folder>` compiles what changed and runs it. While playing, saved code and shaders
  appear by themselves. A file with a mistake is used as it was before, so it holds up nobody else.
- Run `engine/kengi check games/mokaa games/waha games/course games/yard games/herd` after every change, with `--bots 20 --delay 100 --loss 2`.
  After a change to drawing look at the picture. `--eye x,y,z,yaw,pitch` takes it from a fixed place, `--clock 290` at night in `waha`.
- The time of a `check` passes only from picture to picture. A busy computer makes it slower, but the same command always gives the same
  match, with pictures and without, and the report ends the line of the server with a number that only the same match has. So several may
  run at once. Only while one measures its times do the others wait, and only those that are `check` too.
- `engine/kengi tour games/mokaa --maps local/mokaa --bots 8,12,16 --blind --release --seconds 8` plays every map of a folder with each of
  these numbers, and says in the end which matches were wrong and each kind of fault once, where it was worst. Without `--blind` it also
  looks at the pictures. Run it before every commit that changes how people move or what a map holds.
- `--press 2:escape,2.5:down` presses keys at these seconds, such as those of a menu. `--home <folder>` lets a check begin with what was
  chosen there.
- `kengi --rehearse 8:enter,9:-0.7x0.2,10:/tmp/a.png,11:end` goes through a menu in the real program of the window: keys, places to point
  at and pictures. With `SDL_VIDEO_DRIVER=offscreen SDL_AUDIO_DRIVER=dummy` nobody sees or hears it.
- Several `--eye` in one run give a picture and times for each, which is much quicker than several runs. `--stand` lets the first player
  stand still, look somewhere and press keys.
- `check` looks at every body in every picture: feet that slide or sink, knees, hands in walls, sudden jumps, also of the view. For each kind of fault it says
  how often, how bad, when and where, and puts a photograph of the worst moment, with the bones drawn over it, into `.made/problems/`.
  What only the whole picture shows, such as one that is all white or black, is photographed through the eyes of the player.
  A small fault may happen in one of a hundred looks, but one five times as large as what is fine is wrong even once. So is whatever
  found no place in the picture, and a player who is corrected although nothing was lost.
  Each kind of fault is also kept as a `.kengi` file beside the photograph: the world two seconds before it, what everybody pressed, and
  how bodies stood. `engine/kengi check <game folder> --blind --again <file>` plays it with the code as it is now, and says within seconds
  whether it is gone. With `--film 9x0.05 --picture a.png` instead of `--blind` it films whoever it was. Take the file somewhere else
  first, because the next check begins with an empty folder.
  What a piece should look like is measured by the piece itself: see `pieces/people/examine.zig` and `watch/`. Things that physics moves
  are measured in `programs/check/things.zig`: in walls, outside of the world, sudden jumps, and whether they ever lie still.
- People that we made are looked at when their files change: `tools/hidden.zig` finds skin that lies deep under clothes, which would come
  through them when a body bends.
- `check --blind --profile` says which functions of the game take its time, on the server and on the computer of the first player. Ask it
  before making anything faster.
- A function that works through many numbers is made hot with `hot.function` and named in one file of `hot/`. Give it whole lists, not
  single items, because each call crosses a border. Its package must not need Vulkan.
- Types that cross the border hold `[2]f32` instead of small vectors, and errors have a named set.
- `--release` lets LLVM compile the engine as one, and the game with it, which takes minutes. Use it to play in earnest, to measure times,
  and to give the game to somebody. Without it `play` runs a game compiled for quick changes, whose updates take twice as long.
- No large tables worked out while compiling: they cost everybody time in every build.
- `--beside <number>` goes along with somebody and films them from outside, and `--through <number>` looks through their eyes.
- `--film 9x0.06 --picture a.png` puts nine pictures, 0.06 seconds apart, on one sheet. Use it for everything that moves.
- The game's Zig file is `.made/game.zig`. Read it when Zig has something to say about a library.
- `tools/kengi/` is what `engine/kengi` runs. What a game makes itself, such as maps and shapes, is a program in its folder `workshop/`,
  written in kaflang with the library `building`. It runs again when it has changed, and saves into `.made/`. The folders of the game are
  libraries for it, so that a map and the match in it can know the same numbers.
- `engine/kengi run <game folder> <tool> [words]` builds and runs a program that a game has for itself in `tools/`, such as one that reads
  the files of another game. The folders of the game are libraries for it.
- `tools/shaders.zig` turns every `layout.zig` into Slang while building.
