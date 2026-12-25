# kengi: what we are proving

kengi is a game engine with no editor. The engine is written in Zig, with its shaders in Slang. It knows no game: what follows is how we
prove it. Games are written in a small language of our own, and later in kaflang, which is a project of its own.

**The test:** `games/mokaa/`, a shooter for many people that takes its spirit from Medal of Honor: Allied Assault (2002) and is a game of
its own: fun for everybody, with shooting that feels better than in the best games, and pictures that stun. The original's levels and
numbers are where we begin, not where we must end. When every line under "Done means" is true, the engine is complete enough for real games.

**The second test:** everything the older engine in `~/dev/moqaf/engine` really does, for an open-world city: traffic,
vehicles, people, weather, streaming. The full list, taken from its code, is in `docs/PARITY.md`. It comes after the
first test, because it needs the same base (network, animation, materials, sound) plus much more.

**A small game on the way:** `games/waha/`, an island of blocks where players dig and build together. It tries out the engine and the
language while the original game is not here yet. It has its own name, look and world, and copies nobody's.

What we learned from Godot, Wicked, O3DE, s&box, Stride and others is in `docs/RENDERING.md` and `docs/ENGINES.md`.

## Rules
- Original game files never enter this repository, and neither do maps converted from them. They are read from the owner's installed copy, through a path
  kept in a local, ignored settings file.
- Engine code never depends on those files. Every map, model and sound can be swapped for our own.
- OpenMoHAA is GPL-2.0. Run it to compare behaviour, but do not copy its code.
- Numbers that make the game feel right (run speed, jump height, fire rate, spread, damage) stand together, not among other code.
- A feature enters the language only when this game needs it. Anything the language cannot do is written in Zig.

## Done means

### Game
- [ ] Four modes: free-for-all, team deathmatch, round-based, objective
- [ ] Two maps: one for deathmatch, one with objectives. More maps are content, not engine work.
- [ ] Allies and Axis, with weapon classes and grenades. They begin with the original's numbers, and each change says why it is more fun
- [ ] Every shot is felt: the gun, the sound, what it hits, and whoever is hit
- [ ] What is on the screen helps and looks good: ammunition, health, where shots come from, who shot whom, the score
- [ ] A match begins, ends and changes its level without a hard cut or an empty screen
- [ ] Spectating, score table, chat, server list on the local network
- [ ] The owner, who knows the original, plays a match and is stunned

### Network
- [ ] The server decides everything; clients only predict
- [ ] 64 players in one match, bots included
- [ ] Still smooth at 100 ms delay with 2% of packets lost
- [ ] Linux and Windows players in the same match

### Graphics
- [ ] RTX 4050 at 1080p: steady 60 fps in a full match, with ray-traced lighting
- [ ] The same match runs on the Intel GPU in the same laptop, with simpler lighting

### Working on it
- [ ] Four agents editing at once: normally under half a second from save to result
- [ ] A crash in game code does not take down the engine or lose the match
- [ ] One command plays a full bot match without a window and reports errors, frame times and screenshots
- [ ] Engine and game code under 30 MB, without assets

## Stages
Each stage ends with something playable. Stages 1 to 5 are the first test, stage 6 is the second.

1. **Room:** a lit room, first-person movement, live code changes, and two players seeing each other through a server.
2. **Duel:** one rifle, hits, death, respawn and sound, fair at 100 ms delay.
3. **Team:** the first map, all weapons, character animation, menus, bots, team deathmatch.
4. **Match:** all four modes, the objective map, 64 players, Windows.
5. **Beauty:** ray-traced lighting, materials, effects. Starts after stage 1 and runs alongside the rest.

6. **City:** `docs/PARITY.md`, in the order given there.
