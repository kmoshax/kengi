# kengi

Three projects that live side by side. Read `GOAL.md` for what we are building.

| Folder | What | May use |
|---|---|---|
| `engine/` | a game engine with no editor, in Zig 0.17.1, and its libraries for games in kaflang | the language, in `engine/library/` |
| `kaflang/` | our programming language, with its compiler in Zig | nothing |
| `games/` | in kaflang: `mokaa/`, a shooter for many people, `waha/`, a small world of blocks, `course/`, where people walk over everything that gives feet trouble, `yard/`, seen from above and played with a free mouse, which keeps the engine from taking every game for a shooter, `herd/`, a dog and two thousand sheep, and `madd/`, a city that the sea swallows while everybody fights in it | `engine/` |

`engine/` knows no game: no word such as weapon, team or crouch belongs there. `kaflang/` knows neither games nor engines. Each has a
`CLAUDE.md` of its own.

- `docs/` is what we learned from other engines, the list of features to cover, and `proposals/`: how libraries for kaflang could look.
- `local/` holds files that stay on this machine and never go anywhere else: converted levels, and characters.
- `.made/` in a game's folder is what was made from it. Never edit it.

## Running
```
engine/kengi play  games/mokaa --bots 10
engine/kengi check games/waha --bots 30 --delay 100 --loss 2 --picture /tmp/a.png
engine/kengi check games/mokaa games/waha games/course games/yard games/herd --bots 20 --delay 100 --loss 2
cd kaflang && zig build check
```

## Rules
- Fix the cause, never around it, even when that breaks things on the way.
- Code is understood at first sight: whole names, blank lines between thoughts, one job per function. A comment says only what code cannot.
- No unit tests. Make mistakes impossible to compile, or have `check` catch them.
- kaflang is formatted by `kaf format`, Zig by `zig fmt`, TypeScript by prettier with a width of 140 and no parentheses around a single argument.
- Files from the original game never enter this folder, except in `local/`.
- Keep it small: no feature before a game needs it.
