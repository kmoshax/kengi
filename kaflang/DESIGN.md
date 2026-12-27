# The design of kaflang

A general-purpose language for people who like Swift, Zig, Jai, Go and Rust. Files end in `.kf`.

`examples/` holds small programs: `kaf run examples/words.kf DESIGN.md`.

## The look
- Braces, four spaces, no semicolons, no brackets around conditions. A line ends where it ends, except inside `( )` and `[ ]`, and
  unless the next one begins with a sign that needs something before it, such as `||`, `??` or `+`.
- What does something has brackets, and what is something has none: `print()`, but `area`, `clock` and `list.isEmpty`.
  `area => pi * radius * radius` in a type is worked out whenever it is read. A line that does nothing is a mistake.
- `let` cannot change and `var` can. Types are written `name: Type`, and left out where the value shows them.
- Symbols where programmers expect them: `->` returns, `=>` is a short body, `.done` when the type is known, `a ? b : c`.
- Behind `=>` stands a value or one change: `'"' => isQuoted = true`, `() => count += 1`. The last answer of `? :` and `??` may leave
  instead: `at < end ? items[at] : return null`.
- Types begin with a capital letter and nothing else does. So `Ring<u8, 64>()` is never mistaken for a comparison.
- One way to write each thing, and a formatter that everybody uses: `kaf format`. It decides about spaces, indentation and the comma after
  the last one. Where a line ends is up to whoever writes it, so a body of one short statement may stay on its line: `if hidden { return }`.
- A call that stands alone may have contents: `group { ... }`, `group("tools") { ... }`. Only there, so `if ready {` is never in doubt.
  They are the last thing that the function receives, as in `fn group(title: string, contents: &fn())`, which runs them with `contents()`.
- 26 words are reserved. Nine more (`match`, `state`, `on`, `send`, `using`, `unit`, `kind`, `interface`, `native`) mean something only
  where they begin something, so a field may still be called `state`.

## Names and files
- A folder is one module. Its files see each other. `import file` gives `file.read`, and `import file.*` gives the names themselves, for
  a library used in every line, and `file.read` as well. Your own names win, and a clash between two libraries must be written out.
- `kaf check` says everything that is wrong at once, the first thing of each line, and leaves out what only follows from something else. When
  nothing is wrong, it also names the imports that nothing needs. That is a note, and never holds anything up.
- Whoever comes from another language hears what a thing is called here: `there is no elif here: write else if`. `source/habits.zig` knows
  these words, and nobody looks into it before something is wrong, so they are all free as names.
- A folder in a program is a module too: `import gun` is the folder `gun`, or the library when there is no such folder, and
  `import gun.sight` the folder `sight` in that. It means the same in every file of the program. Folders may need each other in a circle,
  and `import shop` in the program `shop` is what lies in none of them. Only what is imported is read, so pictures, sounds and other
  programs may have folders in there. A folder with an entity or an overlay that nothing imports is a mistake, unless it has a `main` of its
  own. What is native belongs into a library.
- What has no mark stays inside its module. `pub` lets others use it. A `pub` field can be read by others but changed only by its own
  module, and `pub var` lets them change it too.
- In one file a name means one thing, and nothing may hide another name there. What another file of the folder calls `width` may be a
  `let width` here, as long as this file does not use the other one too. There are no global variables, only `const`. `now: Moment => ...`
  may stand outside too, and is worked out whenever it is read.
- Brackets tell what does something from what is something, so those two may share a name: `let total = total(goods)`. In `actor Printer(max: 64)`, `max(1, 2)` is the
  function and `max` is 64. The same holds for fields and for what has a name inside a function. A field that holds a function can be
  called, so there it is the field that is meant, also when it is missing: that is a mistake, and never another function.
- A `pub fn` says what it returns. Files can then be checked at the same time, and a change inside a body never touches the others.
- `-> never` says that a function does not come back, such as `program.end(1)`. So it may stand where a value is missing:
  `let count = text.toInt() ?? stop("no number")`.
- **Arguments** keep their order, and any may be named. Where two neighbours have the same type, the second must be named, or be something
  of that very name: `copy(from: a, to: b)`. Swapping them unnoticed is impossible. A library lifts this with `_` where order means nothing,
  as in `max(_ a: T, _ b: T)`, and so may a struct or a case: `sum(_ left: Expr, _ right: Expr)`.

## Values and memory
- Everything is a value: numbers, texts, lists and structs. `let b = a` gives two that never touch each other. The compiler copies only when
  somebody could notice. So `let all = waiting` and then `waiting = []` hands the list over, as long as nobody works in between.
- What a `kind` makes is the exception, because there is only one of each. A field that holds one is always `Printer?`, since it may be
  gone. One that is gone counts as missing, wherever it was kept.
- Every value has one owner: a variable, a field or a list. It goes when its owner goes. What a block makes goes when the block ends, unless
  it was given to something that lives longer. No garbage collector, no counting, no `free`.
- What is wanted reaches everything inside, through lists, brackets, choices and functions: in `let line: [vec3<m>] = marks.map(at => (at.x,
  0m, at.y))` every `(x, y, z)` is a vector. It never changes what a name already is, and only fills in what is still open. Where nothing is
  wanted, a list takes the type that holds all of its items, so `[0, 0.25]` are two floats.
- `&buffer` lends something to be changed for the length of a call, `for &item in items` for one round, and `if let &user = users[id]` for as
  long as it is there. `users[id]?.age += 1` and `users[id]?.rename("Mona")` do the same for one change, also behind several, as in
  `shop?.best?.count = 3`. It cannot be kept, and nothing can be lent twice at once. There are no other pointers.
- Whoever receives a function says what happens with it. `change: &fn(T) -> To` is only lent: it can be called and lent on, but not kept. So
  what stands in `names.map(name => ...)`, or in the braces behind a call, looks at everything around it where that is, copies nothing, and
  may change it. `press: fn()` may be kept, so it has copies and changes nothing outside. Neither can `return` from the function around them.
- What is lent is code of whoever calls. When it fails, the function it was lent to ends too, and hands that on without knowing about it:
  `let prices = try words.map(word => try price(word))`. So `try` stands in both places where the reader leaves, and `map` is written once.
- A function that is written right in the call has no other owner, and one that is declared, as in `names.map(shout)`, holds nothing. So both
  are lent without a sign. Only one that somebody keeps under a name is lent like everything else: `names.map(&change)`.
- A function may stand inside another one, and is known from there to the end of the block. It sees what is around it as that is when it is
  called. It changes none of that except what `self` holds, because a change shows where the call is: `add(&total)`.

## Missing, failing, waiting
| Written | Means |
|---|---|
| `T?` | may be missing: `a ?? b`, `a ?? return`, `a?.name`, `if let user = find(id) { }`, `while let` |
| `T!`, `T!Mistake` | may fail, with any error or only these |
| `fail notFound()` | leaves with an error. `return` always means success |
| `try` | hands on the error of anything after it, as in `try a() + b()`. `catch why { ... }` handles it here and must leave, and `catch why => value` gives something else |
| `wait` | stays for an answer from somebody else, and others may run meanwhile. One is enough for everything after it, like `try`. `wait (a(), b())` asks both at once, and fails when one of them does. `wait all.mapTogether(each => wait ask(each))` asks as many at once as the computer has threads, or `atMost`. What runs like that looks at everything around it, and changes nothing there |
| `send` | does not stay, and there is no answer |

- `on` is reached from outside, by a library, `send` or `wait`. `fn` is an ordinary call from inside.
- Everybody may read a thing, and only the thing itself changes what it holds. Others send it something.
- What is sent arrives in the order in which it was sent, once the handler that sent it has ended. So a handler always finishes before
  anybody else begins. What a `send` could not do is told to the library, because nobody waits for it.
- `remove()` takes a thing away when everything that was sent has arrived. Until then whoever holds it can still read it.
- A handler that receives nothing has no brackets: `on start { }`. What the library gives is named without its type, and only when it is
  used: `on tick(time)`. What others send has its types: `on paid(amount: int, from: Account)`.
- A function that waits is not marked, but every call to it is, so the places where time passes can be seen. What has no brackets, what
  somebody keeps to call it later, and constants never wait.
- What takes long is written in Zig as `native on`: `try wait file.read(path)`. Whoever waits stays where it is, and everybody else goes on.
  All code in kaflang runs on one thread, one after another, so nothing needs a lock. Only what is slow runs beside it.
- `import json` turns values into JSON and back: `let settings: Settings = try json.read(text)`. The type that is wanted says what has to stand
  there, and a text that does not fit says where: `2:57: guns[2].weight: wanted a number, found "heavy"`. `Data` in `<T: Data>` is every
  type that is made only of numbers and texts, without anybody saying so.
- `import data` has a map that is still there when the program begins again, wherever it was stopped: `var accounts: data.Kept<string, Account>
  = try wait data.open("accounts.json")`. `try wait accounts.keep(["mona": mona, "omar": omar])` keeps both or neither, and stays until the
  disk has them. `accounts.all` is an ordinary map, so a store needs no language of its own to be asked something.
- `import deflate` makes bytes smaller with `deflate.pack(bytes)`, and gives them back with `try deflate.unpack(packed)`. `form: .zlib` and
  `.gzip` have a sum behind the bytes, and `unpack` says so when it is wrong. `atMost` keeps the bytes of a stranger from filling the memory.
- `import program.*` starts other programs: `try wait Program("git", ["status"]).run()`, and `wait (a.run(), b.run())` two at once. They
  are ended with the program that started them, together with what they have started, also by a crash or Ctrl-C, but not by `kill -9`.
- One thing does one job at a time, even while it waits, so no two handlers ever meet in its fields. Whatever comes meanwhile stands in line.
  Two that wait for each other are a broken program.
- The program ends when `main` has ended and nobody waits any more. A library that keeps the things of a kind itself, in Zig, gives nobody
  time to wait for something slow, and the compiler says so.
- An index out of range, a number too big, or `crash("why")` is a broken program, and cannot be caught. It stops its handler, and
  the library says what happens then.

## Numbers and texts
- `int` and `float` have 64 bits, and `u8`, `f32` and the others are there when the size matters. An `int` goes into a `float` by itself.
  The way back is `floor()` or `round()`. `/` of whole numbers rounds down, and `%` is never negative.
- A number that is almost nothing, below 2e-308 or with 32 bits below 1e-38, counts as nothing. Processors take up to a hundred times as
  long with these, and every sound that fades away and every speed that dies down would get there.
- `+% -% *%` go around at the end. `1_000_000`, `1e-6`, `0xff` and `0b101` are numbers.
- **Units:** `unit m`, `unit ms = 0.001s`, `unit deg = 0.017453293rad`. A unit touches its number, and dividing has spaces: `10m/s` is a
  speed, and `10m / speed` is a time. A unit may count whole things: with `unit piastre: int` and `unit egp = 100piastre`, adding up money
  is always exact.
- What is written out is worked out exactly and rounded once, so `9mm == 0.009m`. `(size)mm` divides by 1000 instead of multiplying by
  0.001, because no float is exactly 0.001.
- One unit may follow a bracket and holds for everything in it: `(0.6, 1.75, 0.6)m`.
- **Vectors:** `vec2`, `vec3` and `vec4` are numbers side by side, `vec3<m/s>` with a unit and `vec3<int>` with parts of another type.
  `+ - * /` work on all parts at once, and `*` and `/` also with a single number. `(x, y, z)` is one where one is wanted, and so is `0`.
  They have `length`, `direction`, `dot()` and `cross()`, and `(x, 0m, z).length` asks for them too.
- `T*T` is what comes out of a `T` times a `T`, so a function for any unit can say what it gives. `sqrt(9m*m)` is `3m`.
- `import math` has angles, `sin()`, `mix()` and `ramp()`.
- **Ranges** say where they end: `0..<10` stops before, `1..=9` reaches it. A bare `..` is a mistake. With sums in it, it has spaces:
  `top - 3 ..< top`. Something that receives one says `Range<int>`.
- **Texts** hold code in `{ }`, and `\{` is a brace. `"""` begins a long one. A text has no `[0]` and no length of its own: `text.letters`
  or `text.bytes` says which is meant. `'a'` is one letter, and goes into a text by itself. It is no number, but `int('a')` is one.
- `text.words()` is what stands between spaces, and `split(", ")` what stands between these. `if let name, value = line.cut(at: "=")` takes
  apart what is there once, and `if let name = path.without(end: ".kf")` takes off an end or a start.
- **Lists** answer the usual questions: `people.sorted(by: person => person.age)`, `prices.largest()`, `goods.sum(good => good.price)`,
  `names.find(name => name.isEmpty)`, `names.joined(", ")`. `ages.keys` and `ages.values` of a map are lists, and a range can be asked too, as in `(0..<3).map(row => row * 2)`. What may be sorted
  is `Ordered`: numbers, letters, texts, `bool`, and several of them side by side, so `by: person => (person.town, person.name)`. There is
  no `reduce`, because a `for` with a `var` before it says the same and is read more easily.
- `[0; 100]` is a list with the same value a hundred times. How often may be worked out: `[0.0; width * height]`.
- **Counted texts:** `match plurals.arabic(count) { one => "عضو واحد", ... }`. `import plurals` knows for 48 languages which forms a whole
  number takes in them, and each gives an enum with exactly these, so a text that lacks a form does not compile.
- `a + b` puts two lists one after another, as with texts, and `list += more` moves what is there only when there is no room behind it.
- **Bytes:** `u32(size).bytes` and `points.bytes` are numbers as they stand in a file, the smallest byte first. `bytes.u32(at: 4)` reads one,
  and `let points: [vec3<f32>] = bytes.numbers(at: 80, count: 3)` many. The type always says how large they are in there.

## Types
- `struct`, `enum` whose cases carry values, and `match`, which must answer every case: `1, 2 =>`, `'a'..='z' =>`, `card(number) =>`.
  When the enum itself may be missing, `null =>` is one case more.
- A type may lead back to itself: `struct Node { next: Node? }`, or `enum Expr { number(value: float), sum(left: Expr, right: Expr) }` with
  each case on its own line. It is a value like any other, and needs no sign: the compiler puts the inner ones elsewhere in memory. What
  nobody could ever make, because each one needs another, is refused.
- `match` without a value asks one question after another: `match { full => stop, empty => fill, else => wait }`, each on its own line.
  It takes the place of `?` inside `?`.
- `interface` is what several types can answer. `struct Circle: Shape` says so. `<T: Shape>` is decided while compiling, and `[Shape]` holds
  a mix.
- `using` puts one struct inside another and uses what is in it directly, as `player.walk()`. No inheritance. Own names win, and a clash
  between two of them must be written out. A function may also receive something with `using`.
- A struct may define `+ - * / <` for itself. No new symbols can be made. `==` and printing work by themselves.
- `fn(int) -> bool` is a type, and so is `(vec3<m>, bool)`. `let name, age = split(line)` takes one apart,
  and so do `if let word, count = next()` and `for x, y in places`. Several places take several values,
  as in `a, b = b, a`. `_` stands where nobody needs one, any number of times: `let place, _, _ = slide()`, `place, _ = way()`,
  `for _, price in prices`. Its parts have no numbers, because `.0` tells nobody what it is.
- What has a `<T>` finds it in what it is given: `Box(3)` is a `Box<int>`, and `Answer.is(3)` an `Answer<int>`. Where nothing shows
  it, `Box<int>()` or `let box: Box<int> = Box()` says it.
- **`state open { }`** holds fields, functions and handlers that exist only in that state. From elsewhere it is something that may be
  missing: `open?.visitors`. A state may carry values, `state closed(reason: string)`, and the first one is where it begins.
  `state = .closed(reason)` changes it at once, and nothing of the old state can be used after that. A handler of the state wins over one
  of the same name outside of it, which is for all other states.
- `keys: [Key?; Deed] = null` has one place for each case of the enum `Deed`, and `keys[.jump]` is always there. Nobody counts the cases,
  and `[.left: 1, .right: 2]` for an `[int; Side]` has to name every one. `for deed, key in keys` goes through them in the order of the
  cases, which is also the order in which they are worked out. A file has them by their names.
- `payment == .card` asks which case it is, whatever it carries, and is false when there is no payment. `Weekday.all` is every case, when none of them carries something.
- **`kind`** lets a library add a word of its own, such as `actor` or `service`, and says what its handlers are given. With
  `using page: Page` the functions of what is given are called directly. Only the handler that is given one can call them, so nothing else
  needs a rule against it. `Actor` is any thing of the kind `actor`, `Actor.all` are all of them, and `actor as? Printer` asks for one sort.
  A handler that gives something has to be there in every thing, and in every state. `on key('q')` runs only for that key.
  A short answer needs no braces: `on weigh -> float => weight`.
- A kind may also say what all of its things have: `label: string => "nobody"`, or without `=>` when each of them has to say so itself.
  Something that the thing uses may answer for it.
- `native fn` and `native clock: s` have no body, because they are written in Zig. So is `native on`, which takes long. That Zig knows what
  the library `shapes` declares as `@import("root").types.shapes.Size`, except for what has a `<T>`.
- The things of a `native kind` are kept by its library, which may save them, send them elsewhere, or look at how they were before. They hold
  only what has a fixed size.
- A library with a `pub fn main` begins the programs that have none of their own.

## What it takes from others
| From | What |
|---|---|
| Swift | `let` and `var`, `.case`, named arguments, `if let`, `?.`, `as?`, values instead of shared objects |
| Zig | `try`, `defer`, `T!`, `*%`, work done while compiling |
| Jai, Go | `using`, a folder as a module, the order of `&` and `<<` |
| Rust | `match` that must answer every case, enums that carry values, `..=` |
| Kotlin | `?? return` leaves when something is missing |
| Our own | units, `state`, `on` with `send` and `wait`, `kind`, and arguments that cannot be swapped |

## Not settled
1. **Memory** is decided on paper. The first thing to measure is how often values are really copied.
2. **Giving up after some time.** Whoever waits for something slow stays until it answers, so each library has to fail by itself.
3. **How strong `kind` should be:** only what libraries need now, or it becomes a second language.
4. **Reading the fields of a type while compiling,** which stores and other formats need. Until then a library does it in Zig, as `json` does.

## Order of work
1. The core of the language, with a compiler in Zig.
2. An editor extension with colours, and the formatter. The one for VS Code is in `editor/`.
3. The compiler written in kaflang itself.
