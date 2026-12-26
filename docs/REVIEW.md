# The engine, reviewed

Written 2026-12-26. Read at `af44e7f`, lines checked again at `71133da`.

**Where it stands on 2026-12-26, 23:45.** Done: 1 to 6, 8, 10 and idea A. For 6 the maps got faster without ray queries, because all of `light` on Anzio is 0.4 ms
(`docs/research/real-maps.md`). Of 9 the face is done, the scene that waits is not. Open: 7, and the ideas C, D and E. 64 players in release on a quiet
computer (5): 3.0 ms for a tick on average, 12.2 at worst and 39 kB/s to each on `mohdm2`, and 1.9, 6.4 and 9 on `obj_team3`. The worst tick should be under 8.
Measured on the RTX 4050 laptop (12 threads) in a copy of the project, while others were compiling, so times are rather too high than too low.

- **[M]** I measured it. **[C]** I read it in our code. **[I]** my conclusion, not tested.
- Links were opened, unless it says otherwise. All but the slides of id Software were read through a tool that sums pages up.

## 1. Verdict

For its age the engine is remarkable: the split into a game and an engine process, `check`, and the order of a picture are better thought out than in much older engines.
It is a very good engine for one kind of game: a shooter with up to 64 people in one small place.
What holds it back most is not a missing feature. It is that **`check` says "all fine" when it is not**, and agents believe it.
Second, the whole world goes to everybody in every snapshot, so world size and player count hit a wall that is already close.
Third, the picture misses the goal of 60 a second on real maps and with 64 people, and nothing reports that.

**Where it stands**, on the evening of the same day:

| Item | State |
|---|---|
| 1, 2, 3 | done |
| 4 and idea B | done in `24706d4`: 180 → 50 kB/s for each of 64 players, and 2200 moving things in one match |
| 5 | done, but the review was wrong about where the time goes. Of about 8 ms with 64 players, standing bodies took 1.2 ms, looking for faults 2.4 (only in `check`), and those who fall 3.3. Now those who stand move on four threads beside those who fall, and a fall is worked out 960 times in a second instead of 16 times in every picture. Moving 64 people took 4.1 ms at the median and takes 2.6, of which about 1.9 are looking for faults. Measured on a busy computer; the 8 ms at worst in release still have to be measured on a quiet one |
| 6 | in work |
| Idea A | done in `f5993d3` |

## 2. What is good and must stay

- **Game and engine are two processes with shared memory** (`host/host.zig`). A crash in a game costs one restart, and a bad version falls back to the last good one. Bevy's hot patching covers only the binary crate, and skips a system whose parameters changed ([Bevy 0.17](https://bevy.org/news/bevy-0-17/)). Ours takes any change.
- **The world moves between versions by the names of its fields** (`library/engine/native/saving.zig:82`). This is the most valuable piece of the engine. Section 4 builds on it.
- **`check` looks at bodies and pictures, not only at numbers** (`watch/`, `programs/check/evidence.zig`), and photographs the worst moment. I know of no engine that ships this, but did not search long. Epic's performance plugin runs a scene and collects tables ([forum](https://forums.unrealengine.com/t/automated-performance-testing-plugin/2690779)).
- **Pieces are one list at compile time** (`build.zig`), and packages may only use what they name. Wrong dependencies do not compile. That replaces a plugin system.
- **Fast parts by LLVM, the rest by Zig's own backend** (`hot/hot.zig`), with a border that does not link when both sides disagree. From an empty copy to a finished match took about one minute [M]. A whole release build took 56 s [M].
- **The network knows only bytes** (`network/`), and looking into the past is a copy of the whole world, so walls and doors move back too. Simple, and right for up to 64 people.
- **Physics is plain data without pointers** (`physics/`), with the kind of solver that its author chose for Box2D 3 ([Solver2D](https://box2d.org/posts/2024/02/solver2d/)). It can be copied and repeated, which item 7 needs.
- **The order of a picture is written by hand** (`renderer/renderer.zig`) and can be read in one go. Keep it. A render graph would hide it.
- **Text is shaped by our own code, Arabic included** (`outlines/`).

## 3. The list

### 1. Hot reload is dead in every copy that lies in `/tmp` (quality, hours)

**Wrong.** Agents work in copies under `/tmp`. There, saved game code reached the match at most once in both sessions I tried, and then never again.

**Proof [M].** Five changes to `grenade.kf` in a running `serve`: one arrived. In a run of the compiler alone, Zig took 43 to 369 ms for each of three changes, but reported `install mokaa cached`.
The program in `.zig-cache` and the one in `.made/bin` had the same size and time, but different contents.
The cause: Zig writes into the mapped program in place. On tmpfs, a second write to a page that is already mapped does not change the time of the file; I confirmed that with ten lines of Python. Zig's `updateFile` compares only size, time and permissions, so it does not copy. `Host.stamp` (`host/host.zig`) looks at the time too.
I did not test this on the disk of the main folder. There the time may also stand still for quick changes, until the page is written out [I].

**Do.** Never ask the time. Replace `addInstallArtifact(game)` (`build.zig:123`) with a step of our own that always copies when the compiler ran.
Then measure again. My only valid measurement from save to running was 1.27 s on a very busy machine. The parts add up to 0.3 to 0.9 s, and the goal is 0.5 s.

**Also.** `/tmp` was completely full while I worked, and `/home` has 4 GB left. `engine/.zig-cache` alone had 9.5 GB. `kengi` should throw away what is old in its own caches.

**Done when** `check --live` changes a number in its own copy of a game five times, and complains if any change needs more than 0.5 s.
**Depends on it:** everybody's speed.

### 2. `check` says "all fine" when it is not (quality, 1–2 days)

**Proof [M].** `check games/mokaa --map local/mokaa/mp_anzio_lib.kengi --bots 20` ended with **all fine**. In the same report:

| | was | goal |
|---|---|---|
| GPU for one picture | 20.65 ms average | under 16.7 ms |
| age of a picture | 83.5 ms after the hands were read | not set |
| worst tick | 82 ms | 16.7 ms |
| the view jumped | 0.859 m | 0.15 m by our own rule |
| world to be seen | after 25.5 s | not set |

**Four causes [C].**
- Times, traffic and memory are printed but never judged.
- `rare = 1` (`app/check.zig:18`) forgives whatever is wrong in less than 1 % of looks. With 64 players it forgave hips that jumped 2.9 m. A share is right for small faults and wrong for large ones.
- The check for wrong prediction needs `missed == 0` (`app/check.zig:77`). With the recommended `--loss 2` nearly every run misses an input, so it is switched off exactly where it matters. I saw corrections up to 1.84 m that nobody accused.
- What does not fit is dropped in silence: boxes (`bridge/bridge.zig:294`), and likewise puffs, flashes and people above 128.

**Others.** Epic's plugin collects the numbers; whether it judges them the page does not say ([forum](https://forums.unrealengine.com/t/automated-performance-testing-plugin/2690779)).

**Do.** Each fault gets two limits: a share for small ones, and a size that is never forgiven. Judge correction by its size compared with what a missed input can explain. Count what was dropped and accuse it. Let a game state its budget in its own source (GPU, CPU, tick, kB/s, start) and judge the worst of a hundred pictures, not only the average of 40 (`app/session.zig:40`).
Time depends on who else is compiling. So accuse only what is over budget twice in a row, or count work instead of time where that is possible.

**Done when** the command above fails and names all five lines.
**Depends on it:** every item below. Without it nobody can tell whether they helped.

### 3. The same match is not the same when pictures are drawn (quality, one hour)

**Wrong.** `engine/CLAUDE.md:60` promises that the same program always gives the same match. That holds with `--blind` only.

**Proof [M].** The same command three times: worst correction 1.562 m, 1.839 m and 0.000 m.
The cause is one line, `app/session.zig:187`: before the player joins, real time goes into `player.advance`. With `dt` there instead, three runs gave the same numbers: 62 m, 0.732 m, 73 kB/s.

**Others.** Factorio replays a match and compares a checksum in every tick, so it knows the first tick that differs ([FFF 47](https://cf-www.factorio.com/blog/post/fff-47)).

**Do.** Fix the line, but see that the opening still looks right, because it is shown in real time on purpose. Then print one checksum of all worlds at the end of `check`.
**Done when** `check --twice` compares both checksums and names the first tick and field that differ.
**Depends on it:** ideas A and D in section 4.

### 4. The whole world goes to everybody (architecture, 1–2 weeks)

**Wrong.** `sendSnapshot` (`network/server.zig:266`) sends the same world to each player, cut into parts. If one part is lost, all of it is lost.

**Proof [M].**
- 64 players, of which two were real clients: 182 to 194 kB/s to each. With 64 people that would be about 12 MB/s from the server. A snapshot takes 5.5 packets on average. With 2 % of packets lost, **9 to 10 % of snapshots** did not arrive (646 of 716 did, and a few were still on their way). With 22 players it was 4 to 5 %.
- A small game of moving units, written for this review: 1000 units need 1.1 MB/s to each player. With 1800 units **nobody can join**: the first snapshots overflow the receiving socket, and the system counted 3276 dropped packets. 2200 units do not compile, because the world is above 192 KiB (`bridge/bridge.zig:22`).
- Everybody receives where every enemy is, and their health. A changed client can see through walls.

**Others.**
- Riot sends an enemy only shortly before they can be seen, using a table of what sees what. It takes under 2 % of the server's time, and total work went down ([Riot](https://www.riotgames.com/en/news/demolishing-wallhacks-valorants-fog-war)).
- Unreal's Iris filters by owner, connection, group, or cells near the player ([Iris](https://dev.epicgames.com/documentation/en-us/unreal-engine/iris-filtering-in-unreal-engine)).
- Unity fills one packet with what is most important, and the rest waits ([Netcode](https://docs.unity3d.com/Packages/com.unity.netcode@1.6/manual/ghost-snapshots.html)). Fiedler does the same and adds up priority, so nothing starves ([State Synchronization](https://gafferongames.com/post/state_synchronization/)).

**Do, in this order, and stop when it is enough.**
1. Send fewer bits: a place is 24 bytes today, and would be 6 to 8 in millimetres. One or two days.
2. Make each packet useful alone: whole entities, each with the tick it belongs to. Then 2 % lost is 2 %.
3. A list per player of what they receive, chosen by the game or by what can be seen.

**Watch out.** Prediction and `worldAt` expect a complete world. Part 2 changes that contract, so do it before there are more games.
**Done when** 64 players need less than 60 kB/s each, 2 % loss costs under 3 % of updates, and 2000 units can be joined.
**Depends on it:** strategy, larger worlds, fair play against strangers.

### 5. One thread moves everybody (quality, 3–5 days)

**Proof [M].** Release build, time in `draw` on the main thread: 3.0 ms with 16 players, 8 ms with 64. The worst pictures took 14.7 to 18.0 ms, so 60 a second is missed. That is about 0.1 ms for each person more.
`Company.move` steps one body after the other (`pieces/people/company.zig:72`). Nothing in a picture runs side by side. Meanwhile six places start threads of their own, among them hills, paths, forest and coast.

**Do.** Measure first how the 8 ms split between moving, faces and lists; I did not. Then give `crew/` one more use: run a list of equal jobs and wait. Bodies read the world and write themselves; only `pile` is shared and has to come before or after. Let the six others use the crew too.

**Done when** 64 players in release stay under 8 ms at worst, and `check --blind` gives the same match as before.
**Depends on it:** the goal of 64 players; crowds in any other game.

### 6. Real maps are too slow, and the card's ray hardware is idle (architecture, 1–3 weeks)

**Proof [M].** 1920×1080 on the RTX 4050:

| Map | GPU | lit | light | solid |
|---|---|---|---|---|
| mokaa's own | 6.2 | 1.8 | 2.2 | 0.5 |
| mp_berlin_tow | 11.8 | 4.5 | 3.0 | 1.2 |
| mp_anzio_lib | 20.7 | 7.0 | 4.0 | 2.0 |

On the Intel GPU mokaa's own map took 19.7 ms, although the world was already drawn at 640×360.
No file in `engine/` uses ray queries or acceleration structures [C]. All rays walk our own tree in a compute shader. `GOAL.md` asks for ray-traced light on this very card.
What ordinary surfaces mirror comes from probes only (`shaders/lit.slang:73`), so wet stone and metal look flat [I].

**Others.** id Software counts on hardware rays, uses them only to ask what is visible, and keeps shaded results in caches. Probes trace 16 to 64 rays each, then one ray per pixel at half or quarter resolution. Indirect light costs about 2 ms on a PlayStation 5 at 1440p, and even they left rays for reflections off on consoles ([slides, 2025](https://www.advances.realtimerendering.com/s2025/content/SOUSA_SIGGRAPH_2025_Final.pdf)).

**Do.**
1. Find out why `lit` is four times dearer on Anzio. I do not know. It is the largest part, and it may have nothing to do with rays. One day.
2. Put one function between shaders and tree: what does this ray hit. Give it a second body with ray queries, chosen when the program starts. The old one stays for cards without them.
3. Only then one ray per pixel at half resolution, with the probes as the last resort.

**Done when** `check` prints both ways on the same map, the pictures agree, and Anzio is under 14 ms.
**Give up part 2** if hardware rays do not at least halve `light` on Anzio.

### 7. Whatever has weight cannot be predicted (architecture, 1–2 weeks)

**Wrong.** Bodies step only in the server's tick. `predict()` (`library/engine/native/match.zig:253`) repeats the updates of what I play, never physics. A driven car would answer after a full round trip. Games also get boxes only, and `.joints = 1` (`library/physics/physics.zig:19`), so there are no wheels, ropes or doors on hinges.

**Others.** Unity runs physics inside the prediction loop, and warns that it costs several steps per picture ([manual](https://docs.unity3d.com/Packages/com.unity.netcode@1.6/manual/physics.html)). Unreal rewinds and repeats, and lists it as the dearest way ([overview](https://dev.epicgames.com/documentation/en-us/unreal-engine/networked-physics-overview)). Jolt has wheels, tracks and motorcycles ([Jolt](https://github.com/jrouwe/JoltPhysics)).

**Do.** Bodies are plain data, so copying them is easy. Predict only the island around what I play, and leave the rest in the past. Open joints to games in the same step.
**Not before** a game with something to drive exists. When it does, this comes first, because it decides how such a game is written.
**Done when** a driven crate in `games/yard` at 100 ms answers in the next picture, with an average correction under 5 cm.

### 8. "Who is near me?" asks everybody (missing, 2–3 days)

**Proof.** `ray` (`library/engine/space.kf:53`) and `keepApart` (`library/walking/walking.kf:97`) go through `Entity.all`. A game has no other way either.
In my game of units, each keeping its distance, a tick took 1.4 ms with 256 units, 6.5 with 1000, 10.2 with 1500 and 14.4 with 2000 [M]. The tick may take 16.7.

**Others.** Detour's crowds use a plain grid of cells ([DetourProximityGrid.h](https://raw.githubusercontent.com/recastnavigation/recastnavigation/main/DetourCrowd/Include/DetourProximityGrid.h)).

**Do.** One grid in the library, filled once per tick from `bounds`. `ray` and `keepApart` use it, and games get `Unit.near(place, reach)`. Say clearly whether it shows the start of the tick or now. I would take the start.
**Done when** a fifth game with 2000 units stays in `games/`, with a tick under 4 ms.

### 9. A story cannot be told (missing, 1–2 weeks, when a game needs it)

Bodies walk, climb and hold by themselves, and that is a strength. But `library/people/people.kf` offers no recorded movement, no gesture and no face, although `DrawBody` has `mouth` [C]. There is no sequence of camera, people and sound either.
Godot moves nearly any property along a track and calls functions from it ([Godot](https://docs.godotengine.org/en/stable/tutorials/animation/introduction.html)).
**Do.** First open the face, which is hours. Then a scene as kaflang code that waits: go there, look at them, say this. No timeline file. It suits agents better than tracks do.

### 10. A player can change nothing (missing, 2–3 days)

I found no settings, no speed of the mouse, no choice of keys, no typed text and no saved game [C]. Escape belongs to the engine (`app/hands.zig`).
**Do.** Settings and keys now, because people who try mokaa need them. Saved games are nearly free: the kept world and its fields are already bytes that a later version can read.
**Done when** `check` saves in the middle of a match, loads in a new process, and gets the same checksum.

## 4. Ideas that break the box

### A. A fault is a file, and new code can play it

When `check` finds a fault it writes the last two seconds: the world, its fields, and what everybody pressed. `kengi replay fault.kengi` plays that moment **with the code as it is now**. An agent then learns in a second whether the repair works, instead of hoping that a new match shows the fault again.

- **Why it could work.** We have the two hard parts: matches that repeat (after item 3), and worlds that survive a change of their fields.
- **Why others do not.** Factorio replays with the same program. Tomorrow Corporation copies the memory of the game, with great success in their own tools ([post](https://tomorrowcorporation.com/posts/how-we-make-games-at-tomorrow-corp-our-custom-tools-tech-demo)). Such a copy means little to a program whose memory looks different. Few engines own both the language and the memory.
- **Smallest experiment, 2 days.** Record twenty faults of mokaa and replay each with the same code.
- **Give up if** fewer than fifteen come back. The danger: how a body moves is kept in the engine (`Company`), not in the world. It may take a longer run-up, or that state has to be written too.

### B. Types decide what travels

`health: secret` cannot reach another player, and code that shows it to them does not compile. A `vec3<m>` travels in millimetres and an angle in 16 bits, because the unit already says what matters.

- **Why it could work.** kaflang knows units, and who owns an entity. Unity asks people to mark each field ([Netcode](https://docs.unity3d.com/Packages/com.unity.netcode@1.6/manual/ghost-snapshots.html)). A forgotten mark is a leak that nobody sees.
- **Why others do not.** Their languages have no units, and their compiler does not know what a player may see.
- **Smallest experiment, 1 day.** Only the rounding, by unit. Measure kB/s with 64 players.
- **Give up if** it saves less than a third, or if rounding makes predictions wrong.

### C. The compiler finds what may run side by side

`kaf` sees what each `on update` reads and writes. Updates that cannot meet run at the same time, and nobody writes a thread. The same list says what has to be predicted: whatever my player can touch.

- **Why it could work.** The language is small, has no hidden pointers between entities, and messages arrive after all updates.
- **Why others do not.** In C++ and C# a function can reach anything, so people have to declare it.
- **Smallest experiment, 2 days.** Do not run anything in parallel. Let `kaf` print the lists for all games.
- **Give up if** in mokaa most updates touch the same entity kinds. Then a grid (item 8) brings more.

### D. The same moment, two versions

`kengi compare old new` plays both programs from the same recorded moment and the same hands, and puts pictures and numbers side by side. Agents can then try five kinds of recoil and show one sheet, where people see at once which is better.

- **Why others do not.** Their state cannot be handed to two different programs.
- **Smallest experiment, 1 day after A.** Two values of one constant.
- **Give up if** the two matches drift so far apart after a second that comparing them says nothing.

### E. `check` goes hunting

Bots play to be good, so they visit the same places. `kaf` can count which branches ran. Let bots choose what leads to a branch that never ran, all night, with `--blind`. Each fault becomes a file (A).

- **Smallest experiment, 2 days.** Count branches in twenty matches with different seeds, and list what no bot ever did. That list alone is worth having.
- **Give up if** a night finds nothing that `tour` did not.

I did not search for earlier work on B to E, so "others do not" is what I know, not what I checked.
Epic plans for Verse to roll functions back and repeat them, which is close to C. Their pages refused my request, and I only saw them quoted in search results.

**Order:** A first. It makes every other repair faster, and D and E need it.

## 5. What we should not build

- **Skipping hidden things (Hi-Z), mesh shaders, geometry like Nanite.** `solid` is 2.0 of 20.7 ms on the heaviest map I tried. Even perfect, it would not save the picture. Bevy measured meshes, not time, and expected little gain at first ([PR 17413](https://github.com/bevyengine/bevy/pull/17413)). Look again when `solid` is above 4 ms.
- **An entity component system.** Our limits are traffic, lists of everybody and one thread. Another way to lay out memory helps none of them, and `entity Player` is far easier to read.
- **A render graph.** One queue and one order do not need it.
- **The same floating point result on every machine**, so that only inputs travel. It is dear, and every library has to obey. Item 4 is enough for the games in sight.
- **Loading a world in parts**, before a game has such a world. Until then: no new code that assumes the world is whole.
- **A plugin system.** The list in `build.zig` is better.

## 6. What I did not look at

- Sound, path finding, water, plants, hills and blocks: only how they connect, not how they work.
- The tailor, clothes, importers, and everything that is not committed yet.
- Windows, AMD cards, two real computers, a network that is not simulated.
- How a match feels. I opened no window and heard no sound.
- Hot reload on the disk of the main folder, and of shaders anywhere.
- Security, beyond noting that packets are not encrypted.
- Two maps of many, each for four seconds. That they are too slow is certain, the exact numbers are not.
