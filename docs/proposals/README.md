# Proposals

How libraries and programs written in kaflang could look. Only `data` and `plurals` are built, and lie in `kaflang/library/`. The language
itself is described in `kaflang/DESIGN.md` and knows none of these words.

| Folder | What it tries |
|---|---|
| `engine/` | how the engine brings its own words, and shares a piece between games |
| `shooter/`, `blocks/` | the two games of today |
| `server/` | a server that keeps data, and money |
| `app/` | one app: its data, its interface, and the web and desktop around it |

## Interfaces and the web
An interface is not a game, and it is not a browser either. Each library keeps to its own work, and the compiler refuses the rest:

| Library | Knows about | Never knows about |
|---|---|---|
| `data` | what stays when the program ends. A map that is kept in a file | who may see it, the screen |
| `ui` | titles, lists, forms, buttons, and where they stand | the browser, games |
| `web` | addresses, HTTP, forms without scripts, search engines, APIs | games |
| `engine` | games | the web |

- **Pieces are named for what they mean:** `title`, `list`, `article`, `form`, `time`. On the web they become the matching HTML elements.
- **Asking and waiting is the normal case.** `wait cart.pay(card)` stays for the answer, and its failure must be handled. `send` shows the
  result before the server agrees, for things like a chat message. `live(...)` keeps a list up to date. The programmer chooses each of them.
- **Nothing may exist only under a mouse,** because a phone has none.
- **Links, forms and the back button** work before any script has loaded.

So that the same views can become native programs one day:
1. `ui` cannot call anything of the browser. Only a file that imports `web` can.
2. Where things stand is defined here, for rows, columns, grids and scrolling, and not as "whatever CSS does".
3. The compiler first makes a description of the interface that belongs to no platform. HTML is one thing made from it.

A trial compiler ran a chat with an earlier shape of this. The shape above has only been read by the grammar, and nothing native was tried.

A **look** draws the pieces, and one line chooses it for the whole app: `look: Material(seed: #5E1233)`. Pieces that belong to one look,
such as Material's `Fab`, stay with it. A **language** holds the texts of an app. A missing text, or a missing form of a number, does not
compile.

## Not settled
1. **States and prediction**, tested at 100 ms delay with 2% loss.
2. **What the old language can do and no sample shows yet:** fields that are not sent, `spawn` and `remove`, and maps as code.
