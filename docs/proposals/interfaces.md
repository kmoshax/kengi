# Interfaces and the web

**A proposal. Nothing is built.** The samples in `app/` and `server/` are whole programs, and today's compiler reads and checks every line of
them against the declarations in `library/`. There is nothing behind those declarations, so none of it ever ran, and nothing was measured.

```
kaf check --library docs/proposals/library docs/proposals/app/site.kf
```

## At first sight
A screen is a thing that holds what one person has open. `show` says what is there now.
```
pub screen Inside {
    title => rooms?.room(id, member)?.name ?? ""
    words: Words
    member: Member
    rooms: Rooms?
    id: string

    draft = ""
    problem = ""

    on show(sheet) {
        follow(rooms)
        let room = rooms?.room(id, member) ?? return

        list(words.messages) {
            for i in 0..<room.messages.count { said(sheet, message: room.messages[i], key: "{i}") }
        }
        form(words.message) {
            field(words.message, &draft)
            done(words.send) { send self.post() }
        }
        text(problem, tone: .bad)
    }

    on post {
        wait (rooms ?? return).post(draft, to: id, from: member) catch why {
            problem = words.refused(why)
            return
        }
        draft = ""
        problem = ""
    }
}
```
The same screens are a website and a program with a window. Only `main` differs:
```
try wait web.serve(port: 8080, reply: request => try request.screen(
    begin: Place.rooms, look: Dates(), open: (place, visit) => open(place, visit, rooms),
))
```
```
try wait window.open(
    title: "مجلس", begin: Place.rooms, look: Dates(), open: (place, visit) => open(place, visit, rooms),
)
```

## Three libraries
An interface is not a game, and it is not a browser either.

| Library | Knows about | Never knows about |
|---|---|---|
| `ui` | what is read, what is used, and how pieces hold each other | browsers, addresses, games |
| `web` | requests, answers, addresses, JSON | games. It knows `ui` only to answer with a screen |
| `window` | a window, and letters drawn into it | the web, games |

What stays when the program ends is a fourth matter: `data` is built, and knows none of these.

**The language gets no new word for this.** `screen` comes from the library, as `entity` does from the engine. Everything else is a function, a
struct, an enum or an interface. That is new in this version: the one before wanted `view`, `model`, `page`, `look` and `language`.

## The ideas
### 1. A piece is known by its words
`button("Send")` is the piece called Send, for the person who reads it, for the one who hears it read, for whoever tries the screen out, and
for the library. Others number the pieces by their place in the code and ask for a `key` where that is not enough. When it is forgotten, what
somebody was writing jumps into another row. Here `item` cannot be written without its key, and two buttons with the same words in the same
part are a mistake, which they are for a listener anyway.

A trial reads like what one would say to a person:
```
try wait home.press("New room")
try wait home.write("Tea", field: "Name")
try wait home.press("Open")
```
**Against it:** words that change by themselves lose the press. "Pay 120 EGP" should do exactly that when the price has just become 150. "Like (5)"
should not, so the number belongs beside the button.

### 2. Pressing asks the screen again
Nothing keeps a function for later, nobody subscribes, and there are no messages to name. When somebody presses Send, `show` runs once more,
and when it comes to that button, its braces run there, where they may change what the screen holds. Then `show` runs again, and only the
difference is drawn. The language allows that already: braces behind a call are only lent.

What follows is worth more than the shorter code: **nobody can press what they do not see.** With the usual way a stranger sends "delete 42"
without ever having had such a button, so [each handler has to ask again](https://phoenix-live-view.hexdocs.pm/security-model.html) whether they
may. Here a press names a piece, and when `show` does not come to it for this person, nothing happens.

**Against it:** `show` runs twice for each press, so it must be quick and may not wait. The compiler refuses `wait` in it only when the library
can say so, which it cannot yet.

### 3. What takes long is a handler of its own
`done(words.send) { send self.post() }`. While `post` waits for the disk or a bank, the button shows that it is at work and cannot be pressed
again. Nobody can pay twice because they were impatient, and nobody has to think of it.

### 4. An address is a case of an enum
```
pub enum Place: ui.Address {
    rooms
    room(id: string)
    signIn
}
```
`link(room.name, to: Place.room(room.id))` is `/room/42` in a browser, and one step forward in a window. `open` must answer every case. So a link
into nowhere does not compile, and neither does a place that nobody has thought of. The same holds for what other programs ask:
`/player/mona` is `Question.player("mona")`.

### 5. Whoever asks is a value that nobody can make up
```
pub struct Member {
    pub name: string
    key: string
}
```
`key` belongs to the folder `people` alone, so only that can make a `Member`. A function that receives one never has to ask whether somebody has
signed in, and one that needs one cannot be called without. This replaces `caller` and `visible`, which were words of the language in the last
version. `model` mixed three jobs, and they are three things now: a struct says what there is, `data.Kept` keeps it, and one `keeper` changes it.

### 6. A server is one function
`serve` borrows a function from a request to an answer, as in Marius Eriksen's
[Your Server as a Function](https://monkey.org/~marius/funsrv.pdf). What it fails with is an answer as well: a `web.Problem` is told as it is, and
of anything else a stranger only hears that something went wrong. `server/shop.kf` is a whole one, with money.

### 7. Where things stand
The parent offers room, the child says how much it takes, and the parent places it. One pass, as in
[Flutter](https://docs.flutter.dev/ui/layout/constraints). There are columns, rows that go on in the next line, and grids. There is no left and no
right in `ui`: things begin at the start, and the language of the person says where that is. Lengths are in `pt`, so nobody can add dots to them.

In a browser the same three become HTML and CSS that do exactly this. `ui` promises only what both can do.

### 8. A look is an ordinary interface
`struct Dates: Look` answers how letters, buttons and fields look, also while they are pressed or at work. The texts of an app are an interface as
well, so a language that lacks one does not compile.

## What the compiler says today
Six mistakes made on purpose in `app/`. This is what it really answers, and no new code was needed for it:
```
home.kf:21:41: Place has no .rom, but there is room
open.kf:9:12: signIn has no answer
room.kf:22:34: this is changed by the function, so lend it with &
rooms.kf:48:46: key belongs to majlis.people alone. Only what is pub can be used outside
words.kf:33:41: few has no answer
words.kf:71:87: English promises to be Words, but has no signIn
```

## Where it would run
| Step | How | What it costs |
|---|---|---|
| 1 | A request, a page of plain HTML. Links, forms and the way back work without any script, and search engines read everything | a new page for each press |
| 2 | The page stays connected, and receives only what is different | a press takes as long as the way to the server and back. What a person has open lies in the memory of the server |
| 3 | The screen itself runs in the browser, as WebAssembly, and only what waits goes to the server | a second program that has to be loaded. It must be clear what may leave the server |
| window | The same description is laid out and drawn by us | letters. Joining Arabic ones and mixing both directions is a library of its own, and the largest part of all of this |

Each step is useful without the next, and no screen changes. The description of pieces, their words and what they do is also what a screen reader
needs. [AccessKit](https://accesskit.dev/how-it-works/) shows that one such tree serves Windows, macOS and Linux.

## Compared
| | What it does well, and we take | What we leave |
|---|---|---|
| React, [Compose](https://developer.android.com/develop/ui/compose/lifecycle) | A function says what is there, and only the difference is drawn | places in the code as names, `key` that can be forgotten, state hidden outside of what is written |
| Elm | One state, and nothing changes behind its back | a message with a name for each press |
| [Xilem](https://raphlinus.github.io/rust/gui/2022/05/07/ui-architecture.html) | A press finds its way down the tree, and may change the state there | lenses between the state of a parent and its child: `&` does that here |
| Phoenix LiveView | The server holds the screen and sends what is different | events that any stranger can send |
| htmx, plain HTML | Everything works before a script has loaded | addresses and pieces as texts that nobody checks |
| [Slint](https://docs.slint.dev/latest/docs/slint/guide/language/coding/positioning-and-layouts/) | It draws by itself, on small devices as well | a second language for what people see |

React, Elm, htmx and LiveView's drawing are described from what is generally known. The linked pages were read.

## What is missing for it
1. **Hearing that a thing has changed**, for `follow`. A count of changes in each thing is enough. The compiler knows which handlers change something.
2. **A function that is kept can never wait**, so `serve` has to borrow the one that answers. That fits here, but a list of handlers would not work.
3. **Saying what a function receives where nothing else shows it**: `web.answer((question: Question) => ...)` is refused.
4. **Saying that a handler must not wait**, for `show`.
5. **Libraries:** a slow hash for passwords, random keys, TLS or a server before ours that does it, and letters for the window.

## To be decided by you
1. Are the words right: `screen`, `sheet`, `field`, `done`, `item`, `part`?
2. A piece is known by its words. Everything in ideas 1 and 2 stands or falls with that.
3. Should step 3 ever come, or is a screen that lives on the server enough? The answer changes what a screen may hold.
4. Which first: the web up to step 2, or the window? The web is much less work, and proves most of `ui`.
