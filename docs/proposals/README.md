# Proposals

What could be built, written down before anybody builds it.

| | What it is about |
|---|---|
| [interfaces.md](interfaces.md) | what people see and use, in a browser and in a window, and servers. With the samples in `app/`, `server/` and `library/` |
| [independence.md](independence.md) | a compiler written in kaflang itself, and programs made without Zig |
| [editor.md](editor.md) | what stands behind the editor, instead of a script |
| `engine/` | how the engine brings its own words, and shares a piece between games |
| `shooter/`, `blocks/` | the two games, as they looked before they were written |

- `app/` is one app: `majlis/` holds its data, its rules and its screens, `site.kf` makes a website of them, `desk.kf` a program with a window, and
  `trial.kf` uses it as a person would.
- `server/` answers other programs: `scores.kf` with what it keeps, and `shop.kf` with money.
- `library/` only says what `ui`, `web` and `window` would offer. Nothing is behind it. So these samples can be checked, and not run:
  `kaf check --library docs/proposals/library docs/proposals/app/site.kf`
- `engine/`, `shooter/` and `blocks/` are older than the engine of today, and were only read by the grammar. How it is now stands in
  `engine/library/` and `games/`.
