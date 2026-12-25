# kaflang

A general-purpose language. `DESIGN.md` says how it looks and why. It knows no games, engines or web: those are libraries.

- `zig build check` runs everything. `checks/meanings.txt` says what code means, `checks/refusals.txt` which mistakes are reported while
  reading, `checks/programs.txt` what is said about whole programs, and `checks/results.txt` what programs print. `kaf self --write` writes
  down what is so now: read the change.
- `source/read/` turns text into the tree in `source/tree.zig`.
- `source/check/` turns trees into a program in which every name points at what it means and every value has a type: `program.zig` and
  `code.zig`. It knows nothing of what comes after it. `Checker.check` is the beginning.
- `source/format/` writes a file the way every file looks. `spaces.zig` has the rules for what stands side by side.
- `source/write/` turns that program into one Zig file, and `making.zig` lets Zig make it, in `.made/`, unless nothing changed.
  `borrowing.zig` says who owns a value and gives its memory back, and `homes.zig` keeps what nobody stores until it was looked at.
  `kaf write` stops at the Zig file, for those who make the program themselves.
- `checks/library/` holds libraries that only the checks use. `stage` shows how one keeps its things itself.
- `library/core/` is there without an import. What lists, texts and maps can do is written there, in structs such as `List<T>`. What is `native`
  there stands in the Zig file with the name of the folder.
- `examples/` must always be without a mistake. `zig build check` looks, and it also wants all files here to be formatted.
