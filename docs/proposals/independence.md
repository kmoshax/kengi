# Independence from Zig

**A plan. Nothing of it has begun.** It says what the language still lacks for a compiler written in itself, the steps, and what can go wrong.
Two things are often said in one breath, and they are apart here: a compiler *written in* kaflang (steps 1 to 3), and programs *made without* Zig
(steps 4 to 6). The first is useful without the second.

## Where we stand
| Written in Zig | Lines | What it is |
|---|---|---|
| `source/read`, `source/format` | 2 400 | text to tree, and back |
| `source/check` | 8 400 | what every name means |
| `source/write` | 3 700 | the program as one Zig file |
| the rest of `source` | 1 800 | commands, starting Zig, the checks |
| `library` | 4 700 | lists, maps, texts, files, programs, JSON, stacks that change |
| `engine` | 52 000 | draws, plays and moves. It is made with Zig as well, and is not part of this plan |

Zig does more for us than making machine code. The file we write leaves these to it:
- **Everything that depends on a type:** copying, giving back, comparing, printing, hashing and JSON are functions of the library that look at a
  type while compiling. About 200 places do that.
- **Generic types:** we write `core.List(T)`, and Zig makes one for each `T`.
- **Stopping at what is broken:** numbers that are too big, places outside of a list, and the line in the crash.
- **Good machine code.** In number work we are as fast as the same program written in Zig, because LLVM makes both.

And it costs: of the 226 ms that `kaf run` needs after a change in the smallest program, less than 2 are ours. With 10 000 functions it is 1.9 s, and
about 0.1 of that is ours. So an own back-end is about waiting less, and not about faster programs.

## What the language lacks for a compiler
A small reader, checker and type table were written to find out, and checked with `kaf check`.

| | Today | Wanted |
|---|---|---|
| **A type inside itself** | `enum Expr { add(left: Expr, right: Expr) }` is refused, and parts have to lie in lists | it works, and the compiler puts the inner ones elsewhere. No sign for that: a value stays a value |
| **Two that mean the same thing** | a name points at its declaration in Zig. Values cannot point | places in a list, with a type of their own: `struct TypeId { place: int }`. That works today, and is what fast compilers do anyway |
| **An interface that changes something** | no promise may change its value | needed for several ways to write a program. An enum and `match` do as well, so it can wait |
| **Several at once** | everything in kaflang runs on one thread | files can be read and checked side by side only when that changes. Our 0.15 s for all of mokaa do not need it |
| **Memory in one go** | each value gives back its own | a compiler makes a million small ones and ends. To be measured in step 1, and perhaps nothing has to be done |

Files, maps, texts, starting programs, exit codes and reading arguments are all there.

## Steps
Each has a proof that a machine can give, and each can be the last one.

**1. The formatter in kaflang.** It needs the reader and nothing else. *Proof:* the same bytes as today's for every `.kf` file there is, and the same
messages for all of `checks/refusals.txt`. *It decides:* if it takes more than twice as long as the one in Zig, that is mended in the language
before anything else is moved.

**2. The checker, then the writer.** Side by side with the ones in Zig, part after part. *Proof:* the same answer to all checks, and the same Zig file,
byte for byte, for mokaa, waha, course and yard. While both exist, every change of the language has to be made twice. So the look of the
language has to be settled before this step, and the step should be short.

**3. The compiler makes itself.** The Zig file that it writes for itself is kept in the repository as the seed: whoever has only Zig makes the first
`kaf` from it. *Proof:* made by itself, and by the one it has made, it is the same file. A rule from then on: the compiler may only use what the
seed already understands, and the seed is renewed now and then.

**4. A form of our own between checking and writing.** A list of small steps, in which nothing depends on a type any more: this memory is copied, that
is given back, this sum may be too big. Everything that Zig works out from types today is worked out here. It is the largest step, and the one that
really makes us free. *Proof:* a writer that turns this form into plain Zig, without a single generic, and all checks answer the same.

**5. The library without Zig.** Its 4 700 lines need memory at an address, calls of the system, and threads. Those get a folder of their own in
the core library, `raw`, which only libraries may import. What is `native` is called in the way of C from here on, so what is behind it may be
written in anything, and the engine stays as it is.

**6. A back-end.** Two, because they have opposite aims:
- **For `kaf run`:** x86-64 machine code directly from the form of step 4, in one pass.
  [TPDE](https://arxiv.org/abs/2505.22610) makes it 8 to 24 times faster than LLVM does without optimising, and
  [copy-and-patch](https://arxiv.org/abs/2011.13127) about 100 times.
- **For `kaf build`:** still LLVM, reached through C or through its own text form. [QBE](https://c9x.me/compile/) aims at 70 % of the speed of
  large compilers with a tenth of their code. For games those 30 % are too much to give away.

## Judged
- **C instead of Zig in step 4** would be quicker to reach, and Nim lives well with it. But C calls things undefined that we promise, and we would
  swap one foreign compiler for another. It is good as the way to other computers, and not as the aim.
- **Making our own optimiser** as good as LLVM is not a plan. Whoever wants "without anything foreign" and "as fast as today" at once has to give
  up one of them for `kaf build`.
- **Translating our Zig by machine**, as [Go](https://go.dev/doc/go1.5) did with its C: its builds became about twice as slow, and the code
  was not how anybody would write it. We would do this for the beauty of the code as well, so no.
- **A seed for no computer in particular**, as [Zig](https://ziglang.org/news/goodbye-cpp/) has one in WebAssembly, with 637 KB. Their reason was
  that they had to keep two compilers alive and make every change twice. While Zig is what makes us, a Zig file is simpler. From step 6 on, theirs
  is the example.
- **The comparison with [Blood](https://github.com/anomalyco/blood)**, which is written in itself: it says that it checks a changed line in 3.6
  million in about 0.2 s. We check everything anew each time, 0.15 s for mokaa with its 6 400 lines and the libraries. What makes the difference is
  remembering what has not changed, and that has nothing to do with the language the compiler is written in. A `pub fn` says what it returns, so
  one file can be checked without the bodies of the others. It could be done today.

## Risks
1. **Wrong machine code** is the worst mistake there is, because it looks like everybody else's. The checks run every program with both back-ends and
   compare, from the first day on.
2. **Standing still.** During step 2 the language hardly moves. If the look should still change, for numbers, tables or graphics cards, it has to
   change before.
3. **Slower for longer.** The compiler in kaflang may be slower than today's. Step 1 finds out while little is lost.
4. **Other computers.** Zig gives us Windows, ARM and macOS as a present. After step 6 each of them is work. So LLVM stays for them.
5. **Finding mistakes.** Zig writes what a debugger needs. An own back-end has to do that too, or nobody can look into a program.

## Advice
Do the first three steps, and do them after the look of the language is settled. They make the language better, because it is used for something
large, and they are what "written in itself" means. Decide about 4 to 6 afterwards, with the numbers from step 1. If waiting is what hurts, look
first at remembering what has not changed, and at a Zig that keeps running, because both are a small part of the work.
