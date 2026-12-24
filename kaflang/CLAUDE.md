# kaflang

A general-purpose language. `DESIGN.md` says how it looks and why. It knows no games, engines or web: those are libraries.

- `zig build check` runs everything. `checks/meanings.txt` says what code means, `checks/refusals.txt` which mistakes are reported and how.
- `source/read/` turns text into the tree in `source/tree.zig`.
- `examples/` must always be read without a mistake.
