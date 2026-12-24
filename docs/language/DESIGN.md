# kaflang: a proposal

A language for people who like Swift, Zig, Jai, Go and Rust. Files end in `.kf`. Nothing here is built yet: the samples beside this file are
the design, and `lang/SPEC.md` describes what works today.

| Sample | What it tries |
|---|---|
| `shooter/player.kf`, `rifle.kf` | a game |
| `engine/words.kf`, `walker.kf` | how a library brings its own words, calls Zig, and shares a piece between games |
| `waha/world.kf`, `builder.kf` | the block game that runs today, with the same logic |
| `server/scores.kf`, `shop.kf` | a server that keeps data, and money |
| `tools/words.kf`, `shapes.kf` | ordinary programs |
| `tools/ring.kf`, `lexer.kf` | code close to the machine, and a piece of kaflang's own compiler |
| `app/rooms.kf`, `views.kf`, `site.kf`, `desktop.kf` | one app: its data, its interface, and the web and desktop around it |
| `app/home.kf`, `languages.kf`, `look.kf` | a ready look, translations, and a look of your own |

One grammar reads all nineteen, and it knows no word of games, servers or pages. That is all that has been checked: not the types, not the
speed.

## The look
- Braces, four spaces, no semicolons, no brackets around conditions. A line ends where it ends, except inside `( )` and `[ ]`.
- What does something has brackets, and what is something has none: `jump()`, but `eye`, `clock` and `list.isEmpty`.
  `eye => position + up * 0.72m` in a type is worked out whenever it is read. A line that does nothing is a mistake.
- `let` cannot change and `var` can. Types are written `name: Type`, and left out where the value shows them.
- Symbols where programmers expect them: `->` returns, `=>` is a short body, `.allies` when the type is known, `a ? b : c`.
- Types begin with a capital letter and nothing else does. So `Ring<u8, 64>()` is never mistaken for a comparison.
- One way to write each thing, and a formatter that everybody uses. A body of one short statement may stay on its line:
  `if hidden { return }`.
- A call that stands alone may have contents: `form { ... }`, `list(messages) { ... }`. Only there, so `if ready {` is never in doubt.
- 26 words are reserved. Nine more (`match`, `state`, `on`, `send`, `using`, `unit`, `kind`, `interface`, `native`) mean something only
  where they begin something, so a game may still have a `match` with a `state`.

## Names and files
- A folder is one module. Its files see each other. `import web` gives `web.notFound`, and `import engine.*` gives the names themselves, for
  a library used in every line. Your own names win, and a clash between two libraries must be written out.
- What has no mark stays inside its module. `pub` lets others use it. A `pub` field can be read by others but changed only by its own
  module, and `pub var` lets them change it too.
- A name means one thing: nothing may hide another name. There are no global variables, only `const`.
- A `pub fn` says what it returns. Files can then be checked at the same time, and a change inside a body never touches the others.
- **Arguments** keep their order, and any may be named. Where two neighbours have the same type, the second must be named, or be something
  of that very name: `copy(from: a, to: b)`. Swapping them unnoticed is impossible. A library lifts this with `_` where order means nothing,
  as in `max(_ a: T, _ b: T)`.

## Values and memory
- Everything is a value: numbers, texts, lists and structs. `let b = a` gives two that never touch each other. The compiler copies only when
  somebody could notice.
- Entities and models are the exception, because there is only one of each. A field that holds one is always `Player?`, since it may be
  gone.
- Every value has one owner: a variable, a field or a list. It goes when its owner goes. What a block makes goes when the block ends, unless
  it was given to something that lives longer. No garbage collector, no counting, no `free`.
- `&buffer` lends something to be changed for the length of a call, and `for &ball in balls` for one round. It cannot be kept, and nothing
  can be lent twice at once. There are no other pointers.
- A function that is passed down may use what is around it. One that is kept takes copies.

## Missing, failing, waiting
| Written | Means |
|---|---|
| `T?` | may be missing: `a ?? b`, `a ?? return`, `a?.name`, `if let user = find(id) { }`, `while let` |
| `T!`, `T!Mistake` | may fail, with any error or only these |
| `fail notFound()` | leaves with an error. `return` always means success |
| `try` | hands the error on. `catch error { ... }` handles it here, and must leave or give a value |
| `wait` | stays for an answer from somebody else, and others may run meanwhile. `wait (a(), b())` asks both at once |
| `send` | does not stay, and there is no answer |

- `on` is reached from outside, by the engine, a request, `send` or `wait`. `fn` is an ordinary call from inside.
- A handler that receives nothing has no brackets: `on join { }`. What the library gives is named without its type, and only when it is
  used: `on update(input, dt)`. What others send has its types: `on hurt(damage: int, from: Player)`.
- A function that waits is not marked, but every call to it is, so the places where time passes can be seen. `update` cannot wait: a picture
  does not stand still.
- One thing does one job at a time, even while it waits, so no two handlers ever meet in its fields. A service answers many at once, and may
  therefore have no fields that change, only stores.
- An index out of range, a number too big, or `crash("why")` is a broken program, and cannot be caught. It stops its handler: a game goes
  back to before it, and a request is answered with 500.

## Numbers and texts
- `int` and `float` have 64 bits, and `u8`, `f32` and the others are there when the size matters. An `int` goes into a `float` by itself.
  The way back is `floor()` or `round()`. `/` of whole numbers rounds down, and `%` is never negative.
- `+% -% *%` go around at the end. `1_000_000`, `1e-6`, `0xff` and `0b101` are numbers.
- **Units:** `unit m`, `unit ms = 0.001s`, `unit deg = 0.017453293rad`. A unit touches its number, and dividing has spaces: `10m/s` is a
  speed, and `10m / speed` is a time. A unit may count whole things: with `unit piastre: int` and `unit egp = 100piastre`, adding up money
  is always exact.
- One unit may follow a bracket and holds for everything in it: `(0.6, 1.75, 0.6)m`.
- **Ranges** say where they end: `0..<10` stops before, `1..=9` reaches it. A bare `..` is a mistake. With sums in it, it has spaces:
  `top - 3 ..< top`.
- **Texts** hold code in `{ }`, and `\{` is a brace. `"""` begins a long one. A text has no `[0]` and no length of its own: `text.letters`
  or `text.bytes` says which is meant. `'a'` is one letter.

## Types
- `struct`, `enum` whose cases carry values, and `match`, which must answer every case: `1, 2 =>`, `'a'..='z' =>`, `card(number) =>`.
- `match` without a value asks one question after another: `match { wet => swim, jumping => 7.6m/s, else => fall }`, each on its own line.
  It takes the place of `?` inside `?`.
- `interface` is what several types can answer. `struct Circle: Shape` says so. `<T: Shape>` is decided while compiling, and `[Shape]` holds
  a mix.
- `using` puts one struct inside another and uses its fields directly. No inheritance.
- A struct may define `+ - * / <` for itself. No new symbols can be made. `==` and printing work by themselves.
- `fn(int) -> bool` is a type, and so is `(vec3<m>, bool)`. `let name, age = split(line)` takes one apart.
- **`state alive { }`** holds fields and handlers that exist only in that state. From elsewhere it is something that may be missing:
  `alive?.health`. A state may carry values, `state dead(killer: Player?)`, and the first one is where it begins.
- **`kind`** lets a library add a word such as `entity`, `world` or `service`, and says what its handlers are given. With
  `using canvas: Canvas` its functions are called directly: `camera(eye, look)`. Only `view` is given one, so drawing in `update` cannot be
  written, with no special rule for it.
- `native fn` and `native clock: s` have no body, because they are written in Zig.

## What it takes from others
| From | What |
|---|---|
| Swift | `let` and `var`, `.case`, named arguments, `if let`, `?.`, `as?`, values instead of shared objects |
| Zig | `try`, `defer`, `T!`, `*%`, work done while compiling |
| Jai, Go | `using`, a folder as a module, the order of `&` and `<<` |
| Rust | `match` that must answer every case, enums that carry values, `..=` |
| Kotlin | `?? return` leaves when something is missing |
| Our own | units, `state`, `on` with `send` and `wait`, `kind`, and arguments that cannot be swapped |

## Interfaces and the web
An interface is not a game, and it is not a browser either. Each library keeps to its own work, and the compiler refuses the rest:

| Library | Knows about | Never knows about |
|---|---|---|
| `data` | what is stored, and who may see and change it | the screen |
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
1. **Memory** is decided on paper. The first thing to measure is how often values are really copied.
2. **States and prediction**, tested at 100 ms delay with 2% loss.
3. **One job at a time while waiting:** what happens when two things wait for each other. Tried with the first real server.
4. **How strong `kind` should be:** only what the engine needs now, or it becomes a second language.
5. **Reading the fields of a type while compiling,** which JSON and stores need. The compiler does it for them until then.
6. **What the old language can do and no sample shows yet:** fields that are not sent, `spawn` and `remove`, and maps as `scene`.

## Order of work
1. The core and the engine's library, with a compiler in Zig. Both games move to it and must play as before.
2. An editor extension with colours, and the formatter.
3. Folders put in order, the old compiler removed.
4. The `data`, `ui` and `web` libraries, after the engine and both games.
5. kcraft, a serious game of blocks, in place of `waha`.
