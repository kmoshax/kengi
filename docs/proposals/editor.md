# The editor

**A plan. Nothing of it has begun.** `kaflang/editor/extension.ts` starts `kaf` anew for each file that is saved, writes texts to files so that
they can be formatted, and finds mistakes by reading what was meant for people. It is also the last TypeScript in the language.

## What it becomes
`kaf serve`: one process that stays, and speaks the
[Language Server Protocol](https://microsoft.github.io/language-server-protocol/specifications/lsp/3.17/specification/) on its input and output. VS Code,
Zed, Neovim, Helix and others understand it. What is left of the extension is a start file of a few lines, because VS Code accepts nothing
else. It is plain JavaScript that nobody has to build, with Microsoft's `vscode-languageclient` beside it:
```js
const { LanguageClient } = require("vscode-languageclient/node");

exports.activate = () => new LanguageClient("kaflang", { command: "kaf", args: ["serve"] }, { documentSelector: ["kaflang"] }).start();
```
The colours stay in `colours.json`, which needs no code.

## In this order
| | What one notices | What it needs |
|---|---|---|
| 1 | Mistakes while writing, not only after saving. Formatting without a file in between | `kaf` reads texts that are not saved yet, in place of those on the disk. Mistakes as data, from which both the terminal and the editor write theirs |
| 2 | Going to where something is made, and seeing its type | the checker knows this for every name, but throws it away. It has to keep what each name meant, by its place in the text |
| 3 | All places that use something, and new names for it everywhere | the same table read the other way |
| 4 | What may be written here | the checker has to go on behind a line that is not finished. It already does so between lines, but not inside of one |

## What to watch
- **Places in the text** are counted in units of UTF-16 unless both sides agree on UTF-8. With Arabic in a line the two differ, and every
  underline would be in the wrong place. We ask for UTF-8 and can do both.
- **Order.** An answer belongs to the text for which it was asked. What was asked about an older one is thrown away, and never shown.
- **Do not make it clever.** Checking mokaa takes 0.15 s, so checking everything again at each pause is good enough. Remembering parts comes
  when a program is ten times as large.
- What the editor shows is asked for as it is shown, and [not as a tree of the language](https://matklad.github.io/2023/10/12/lsp-could-have-been-better.html).

The first row is worth doing soon, because it also gives mistakes as data to everything else that starts `kaf`. The others belong behind the
compiler in kaflang, or they are written twice.
