# Ideas for kaflang

**A draft.** The work was stopped half way. Verdicts are so far, and the before/after pairs of real code are still missing.
What is marked "secondhand" was read in a summary or a wiki, and not in the source itself.

| # | Idea | What the programmer gains | How sure | Cost | Changes the look | Verdict so far |
|---|---|---|---|---|---|---|
| 1 | Values stay apart when a neighbour changes their place | two wrong results are gone | measured | small | no | **applied** |
| 2 | Make a program only when something changed | 230 ms becomes 17 ms | measured | small | no | **applied** |
| 3 | Memory goes when its owner goes | programs that run for days | measured | large | no | **applied**, but building after a change is slower |
| 4 | Move at the last use instead of copying | `people` runs four times as fast | measured | medium | no | **applied** |
| 5 | A function that is passed down needs no memory | 20 ns become 2 ns, and nothing around it is copied | measured | medium | `&fn` where it is received | **applied** |
| 6 | Crashes name the .kf line | finding a mistake at once | measured | medium | no | **applied** |
| 7 | A mistake inside kaf is said shortly, with the .kf line | less noise | tried | small, after 6 | no | **applied** |
| 8 | "There is no cuont here, but there is count" | quicker repair | known from Rust, Elm | small | no | **applied** |
| 9 | Leave out what Zig needs to print stack traces | about 80 ms less for each change | measured on an empty program | medium | no | wait |
| 10 | `kaf watch`, with Zig's incremental building | perhaps 30 to 60 ms after a change | known from Zig, not tried here | medium | no | wait: measure first |
| 11 | Texts that are counted | cheaper copies of texts | known from Swift | medium | no, but breaks "no counting" in DESIGN.md | measured: not worth it |
| 12 | Short texts inside the value itself | fewer allocations | known from CedarDB, Swift | medium | no | wait |
| 13 | `print` writes its parts directly | no text is made to be printed | a guess | small | no | wait |
| 14 | A list of structs stored field by field | faster loops over one field | known from Odin, Zig | large | yes | wait |
| 15 | Our own back-end | quicker building | known from TPDE | very large | no | refuse for now |
| 16 | `wait` for something slow | a file or a bank does not stop everybody else | measured | large | one word at such functions | **applied** |

## Measured before any change
Linux, 12 cores, Zig 0.17.1. Best of several runs, with programs of N functions that a script wrote. Other
programs were running on the machine.

| Functions | `kaf check`, debug kaf | `kaf check`, release kaf | `kaf run`, release kaf |
|---|---|---|---|
| 5 | 7.8 ms | 0.7 ms | 230 ms |
| 100 | 13.3 ms | 1.6 ms | 232 ms |
| 1 000 | 64.2 ms | 9.5 ms | 333 ms |
| 10 000 | 566.8 ms | 76.2 ms | 1.41 s |

- Almost all the time of a small program is Zig's. A plain `zig build` makes a debug kaf. Only `--release` makes the quick one.
- Where Zig's time goes (the program with 5 functions): 225 ms as it is, 231 with `-fstrip`, 228 with
  `-fsingle-threaded`, 212 with both, 203 with `-fno-unwind-tables`, 250 with `-fincremental`, 186 without writing a program.
- An empty Zig program: 203 ms, and 125 ms with stack traces and the segfault handler switched off.
  With `main(init)`: 220 ms and 139 ms.

Against the same programs written by hand in Zig (all with `-Osafe`, and a text of 9.2 MB):

| Program | By hand | kaflang | Memory by hand | Memory kaflang |
|---|---|---|---|---|
| bodies | 21.9 ms | 25.5 ms | 12 MB | 12 MB |
| sieve | 83.8 ms | 119.7 ms | 20 MB | 69 MB |
| texts | 247.7 ms | 50.3 ms | 12 MB | 132 MB |
| people | 1.5 ms | 17.9 ms | 12 MB | 60 MB |
| lexing | 30.9 ms | 338.7 ms | 12 MB | 559 MB |
| words | 52.5 ms | 252.7 ms | 12 MB | 86 MB |

- `texts` is quicker than by hand only because nothing is ever freed. The hand-written `people`, `lexing` and `words` also do the work
  in another way (in place, on bytes), so they show what is possible and not only what the compiler costs.
- 20 000 times `text += "x"` holds 294 MB.
- Copies of lists that were really made: 501 209 in `people` (12 MB), 1 in `words`, none in the others. Texts are shared and never copied today.

Messages for 25 common slips: most are good. Weak ones: a name that is nearly right gets no hint (01, 02, 03, 04, 05), `func`
says "a type begins with a capital letter" (11), and `a++` or a missing `return` says "this line does nothing" (09, 10).

## 1. Values stay apart (applied)
`first(one, change(&one))` saw the changed list and gave 102 instead of 4. `var bytes = word.bytes` followed by `bytes[0] = 65` changed
`word` itself. Now what is only looked at is copied when something beside it changes its place.
- **Against it:** results of native functions, such as `letters`, are now copied once more when they are kept, although they are new.
  Not measured. Idea 3 removes that copy.
- **Proven wrong by:** a program in which two values still touch. `checks/results.txt` has two new parts for this.

## 2. Make only what changed (applied)
The Zig text, the words given to Zig, the Zig files of the libraries and the version of Zig are remembered in `.made/name.made`.

| | Before | After |
|---|---|---|
| `kaf run`, unchanged, 5 functions, release kaf | 230 ms | 17 ms |
| the same, 1 000 functions | 333 ms | 33 ms |
| the same, 10 000 functions | 1.41 s | 130 ms |
| `zig build check`, unchanged | 1.8 s | 0.14 s |

The times after are from the first version, which asked Zig for its version at another moment. The last version was only timed with a
debug kaf: 26 ms for `words.kf`.
- **Against it:** a mark that is wrong runs an old program. 12 of the 17 ms are `zig version`.
- **Proven wrong by:** a change that is not noticed. Tried by hand: a changed library file, `build` after `run`, and a deleted program are
  all made again.

## 3. Memory goes when its owner goes (applied)
Before, nothing was given back until the program ended. The language did not change. DESIGN.md said it already: what a block makes goes when
the block ends.
- Every value has one owner. `source/write/borrowing.zig` says who that is: nobody, somebody else, or whoever asked for it.
- A value that is only looked at and has no owner gets a home, `source/write/homes.zig`. That is a variable of Zig that lives until whoever
  looks at it has finished.
- What is stored is copied, unless it is new. `return x` hands `x` over without a copy.
- A text knows whether it is written in the program, owns its letters, or is a part of another text. `split`, `words` and `trimmed` give
  parts, which are copied only when they are stored.
- A thing gives back what it holds when it has left, and what an old state held when a new one replaces it. What was sent goes when the
  handler has ended.

| Program | Time before | Time after | Memory before | Memory after |
|---|---|---|---|---|
| bodies | 24.7 ms | 25.2 ms | 12 MB | 12 MB |
| sieve | 107 ms | 99 to 122 ms, it differs from run to run | 70 MB | 33 MB |
| texts | 51 ms | 46 ms | 133 MB | 12 MB |
| people | 18 ms | 31 ms | 61 MB | 12 MB |
| lexing | 296 ms | 312 ms | 596 MB | 45 MB |
| words | 258 ms | 261 ms | 85 MB | 60 MB |

`people` copies every person in every round. Before, such a copy was cheap, because nobody gave it back. Idea 4 is for that.

**The price** is that Zig has more to compile after a change (release kaf, the whole of `kaf run`):

| Functions | Before | After |
|---|---|---|
| 5 | 239 ms | 267 ms |
| 1 000 | 399 ms | 539 ms |
| 10 000 | 1.57 s | 2.93 s |

About half of that is won back. Memory is now got and given back by bytes, which Zig makes once and not for every type, and idea 4 writes
fewer copies. All three measured again on the same day, on a quieter computer:

| Functions | Without giving memory back | First version | Now |
|---|---|---|---|
| 5 | 223 ms | 226 ms | 226 ms |
| 1 000 | 336 ms | 413 ms | 384 ms |
| 10 000 | 1.37 s | 2.15 s | 1.86 s |

The rest is the giving back itself. Without the insides of `drop` and `take`, Zig is nearly as quick as before. A `drop` written for each
struct, instead of one that looks at the type, gained nothing.

These programs have a struct of their own for every few functions, and each needs its own code for copying and dropping. A real program has
fewer types, so this is close to the worst case.

**How it was proved**
- The programs of `checks/results.txt` now run with an allocator that finds what is given back twice, too late or never. The three examples
  that compile were run that way as well.
- The memory code was broken on purpose in five ways, and the checks noticed all five.
- 130 programs written at random were compared with what they printed before. 109 were the same, and 20 were refused by the checker. One
  lost two texts, which was a real mistake and is repaired. It now differs only because a default is worked out earlier.
- **Not proved:** things were not tried with random programs yet, only with written ones.

**What it found on the way:** `counts[word, default: make()] += 1` called `make` twice. Now it is called once, and before the new value.

- **Sources:** [Nim](https://nim-lang.org/docs/destructors.html) is the closest: destroy at the end of the scope, move at the last read.
  [Lobster](https://aardappel.github.io/lobster/memory_management.html) decides who owns what while it checks types, and removes about 95%
  of its counting. [Mojo](https://mojolang.org/docs/manual/lifecycle/death/) destroys right after the last use.
  [Mutable value semantics](https://arxiv.org/abs/2106.12678) and [Hylo](https://docs.hylo-lang.org/language-tour/functions-and-methods).
  [Second-class references](https://borretti.me/article/second-class-references) support our rule for `&`.
- **Against it:** a mistake in the writer is now a use after free, where it was only waste before. That is why the checks watch.
- **Not Mojo's way:** Swift had to go back from very short lifetimes, because programs broke
  ([lexical lifetimes](https://forums.swift.org/t/54206)).

## 4. Move at the last use (applied)
```
var next = person        // person is not used again, so its texts and lists move into next
next.age += 1
people = people.map(person => older(person))
```
The language did not change, only what it costs. Nothing of `kind`, `state`, `on`, `send`, `wait` or `using` looks or means anything else.
What is sent already belonged to the handler. Now the handler can pass it on without a copy.
- `source/write/last_uses.zig` walks each function from its end to its beginning, with everything that is still needed.
- `source/write/receivers.zig` looks at everybody who calls a function. A parameter that is stored belongs to the function, when somebody has
  something to give. Otherwise it is only lent.

| Program | Before | After | |
|---|---|---|---|
| people | 28.4 ms | 7.3 ms | memory the same. By hand in Zig it is 1.3 ms |
| sieve | 104 ms | 100 ms | 32 MB became 21 MB |
| words | 269 ms | 257 ms | 60 MB became 54 MB |
| bodies, texts, lexing | 24.5, 44.1, 309 ms | 25.4, 44.9, 316 ms | no gain. The 2 to 4% are not explained |

**A disappointment:** the two games copy almost nothing, so they gain nothing.

**How it was proved**
- What is given back is now filled with 0x55 while the checks watch, so that nobody reads it unnoticed. That found a use after free in this
  work which earlier rounds of random programs could not see.
- Eleven rules were broken on purpose, one at a time. The checks notice nine. One of the other two only costs copies, and the other could not
  be reached by any program that was tried.
- 856 random programs in the last three rounds, also with things in them: 786 printed the same as before and 64 were refused by the checker or
  by the old compiler. 5 took longer than 10 seconds while watched, and are the same when they may finish. One had the use after free.
- **Not proved:** programs with several files or with native libraries of their own were not made at random.

- **Sources:** Nim as above. [Perceus](https://www.microsoft.com/en-us/research/publication/perceus-garbage-free-reference-counting-with-reuse/)
  also uses the memory of the old value for the new one. "Fully-Automatic Type Inference for Borrows with Lifetimes"
  (OOPSLA 2026, DOI 10.1145/3798221) needs no annotations and counts 75 to 100% less than Perceus (secondhand: the paper could not be opened).
  Its language is [Morphic](https://github.com/morphic-lang/morphic).

## 5. Functions that are passed down (applied)
```
paints.map(paint => original.paints[paint].name)     // copied all of `original`, for each call of `map`
```
`map`, `filter`, `any` and `sorted` receive `&fn` now, which can be called and not kept. So what stands in the call looks at what is around it
where that is, on the stack.
- **Measured** (`kaf build`): 1000 times `map` that reads one name out of a struct with 2000 names 137 ms, now 0.1 ms. `numbers.any(n => n == round)`
  20 ns, now 2.3 ns.
- **The first verdict was wrong.** It said that no program would notice, because it was only measured with a number and a text around the
  function. The first tool with a large struct spent two thirds of its time there. What a copy costs shows only with the largest thing that
  somebody may use.
- Two fields of one struct are apart: `level.stock.count(level.paints)` copied all paints, 131 ms for 1000 calls, now 0.005 ms.
- `kaf self` counts the copies of every program in `checks/`, so one that comes back shows in the results. 34 of about 250 copy anything.

## 6 and 7. Crashes and mistakes of kaf at the .kf line (applied)
Before, and after:
```
thread 1742342 panic: index out of bounds: index 5, len 3
/home/.../.made/d.zig:33:20: 0x11f4565 in deep_3 (d.zig)
return list_5.items[core.place(n_4)];
                   ^
... and 13 more lines

d.kf:3: there is no place 5 in a list of 3
    called from d.kf:8
```
The writer begins a new Zig line with a comment such as `//@ d.kf:3` whenever the line in kaflang changes. A list at the end of the Zig file
lets the program itself find the line when it crashes. The same comments show where kaf wrote something that Zig refuses.

| | Before | After |
|---|---|---|
| Changed program, 5 functions | 231 ms | 232 ms |
| 1 000 functions | 330 ms | 338 ms |
| 10 000 functions | 1.28 s | 1.34 s |
| A program that crashes, from start to end | 130 ms | 65 ms, because it leaves no core dump |

- An index below zero is found by the same check as one that is too large, so there is one check instead of two (`sieve`: 114 to 108 ms).
- **Source:** Nim does this with [`--lineDir:on`](https://nim-lang.org/blog/2017/10/02/documenting-profiling-and-debugging-nim-code.html).
- **Against it:** a finished program carries the names of its files. In programs made with `kaf build` some callers are missing, because
  Zig cannot see functions that were put into each other. The line of the crash itself is there.
- **Proven wrong by:** a wrong line. `checks/results.txt` has seven crashes with their lines.

## 8. Names that are nearly right (applied)
```
4:11: there is no cuont here, but there is count
1:12: there is no type called Int, but there is int
17:26: Lamp has no color, but there is colour
```
At most one letter in three may be wrong, and never more than two. Large and small letters count as the same.
Rust states what is similar and does not ask (secondhand). [Elm](https://elm-lang.org/news/compiler-errors-for-humans) shows what good
messages do.
- **Against it:** a wrong hint is worse than none. `length` instead of `count` gets no hint, because the words only mean the same.
- **Proven wrong by:** a wrong hint. None of the 80 older checks of refused programs got one.

## 9 and 10. Quicker after a change
- About 80 of the 230 ms are Zig's stack traces. If kaf explained crashes itself, programs would not need them. **Against it:** a program that
  runs without kaf could no longer say where it broke.
- Zig rebuilds in about 30 ms when it keeps running ([2025](https://ziglang.org/devlog/2025/), [2026](https://ziglang.org/devlog/2026/),
  [0.17](https://ziglang.org/download/0.17.0/release-notes.html)). `-fincremental` alone gained nothing here: 250 ms. **Next:** try `--watch`
  or `--listen` on a made file. **Proven wrong by:** more than 100 ms, or wrong programs.
- kaf itself is not what is slow, so asking only for changed parts ([rust-analyzer](https://rust-analyzer.github.io/blog/2023/07/24/durable-incrementality.html))
  is not worth it yet. [Carbon](https://docs.carbon-lang.dev/toolchain/docs/) also puts quick building first.

## 11 and 12. Texts
- **Counting is not worth it.** It would make copies of texts nearly free, and texts can never form a circle. But a text is only copied where
  two really keep it, since the compiler sees who needs it last and what is only lent. The importer of mokaa, which does more with texts than any
  other program of ours, copies 1.4 million of them while it makes five maps. At 17 ns for a copy and giving it back that is 25 of its 500 ms.
  A counter that several threads may change takes about 5 ns of it back, so 4 % are left to win, for a second way of owning things.
- [German strings](https://cedardb.com/blog/german_strings) keep up to 12 letters in 16 bytes, with two bits that say whom the text belongs to.
- [Go](https://go.dev/blog/allocation-optimizations) puts small lists on the stack first.

## 14. Lists stored field by field
[Odin](https://forum.odin-lang.org/t/how-soa-works-under-the-hood/383) has `#soa`. [ispc](https://pharr.org/matt/blog/2018/04/18/ispc-origins)
explains why hoping for the compiler to find it is not enough. It would need a word in the language. **Against it:** no program of ours needs it.

## 16. Waiting for something slow (applied)
`wait` ran the handler of the other thing at once, like a call, and `file.read` was an ordinary call. So the whole program stood still until
the disk had answered. The look is as it was proposed: `on` means "reached from outside", and a slow function is just that without a thing.
```
pub native on read(_ path: string) -> string!                   // library/file/file.kf
let text = try wait file.read(path)
let map, sounds = try wait (file.read(a), file.read(b))         // both at once
```
**How others do it.** Swift lets an actor take other work while it waits, so that no two can block each other, and
[says itself](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0306-actors.md) that its fields may then have changed after every
`await`. Erlang and Akka keep a waiting actor busy. We do as they do: the fields of a thing never change behind its back, and a circle of
waiting stops the program with the line that closed it. Rust and C# cut a function into steps where it waits. Go and
[Photon](https://photonlibos.github.io/blog-20241014/stackful-coroutine-made-fast.html) give it a stack of its own, and so do we: nothing has to
be made twice, and only whoever really waits pays for it.

| Measured, `kaf build` | Before | After |
|---|---|---|
| `wait` for a thing that answers at once | 1.2 ns | 1.3 ns |
| `send`, and how much memory 50 million of them hold | 27 ns, 765 MB | 27 ns, 13 MB |
| Reading four files of 700 MB | 489 ms, one after another | 219 ms, together |
| 10 000 things that sleep 100 ms each | 1 000 s | 0.13 s, and 42 MB |

- `native/turns.zig` says who comes next, `native/stack.zig` changes from one stack to another, `native/outside.zig` runs what is slow on other
  threads, at most 64 at once. When nobody else has anything to do, it runs at once, and a small program never makes a thread.
- What was removed stays until nobody is left who may still know it. `native/moments.zig` counts that in epochs, after Keir Fraser's
  "Practical lock-freedom" (2004). Before, everything waited for the end of all messages, which never comes in a program that always waits.
- LLVM knows that nobody else changes a variable of Zig whose address is never taken, and does not see that everybody else runs while a stack
  is changed. So the change is hidden behind a pointer that it cannot know. The fast programs were wrong before that, and the others were not.
- A stack has 256 KB of addresses and holds what is used of it, about 4 KB. Under the memory limit of `kaf run` that is room for 16 000.
- **Open:** computers without x86-64, and Windows. `list.map(name => wait load(name))` works since idea 5, one after another.

## What not to do
- **Our own back-end now.** [TPDE](https://arxiv.org/abs/2505.22610) is 8 to 24 times faster than LLVM without optimising, and
  [copy-and-patch](https://arxiv.org/abs/2011.13127) about 100 times, but Zig already has a quick one, and we would lose Windows and debugging.
  [Cranelift](https://rust-lang.github.io/rust-project-goals/2025h2/production-ready-cranelift.html) gained Rust only about 5% of a whole build.
- **Regions as the only way.** Values live too long in them ([Tofte and others](https://elsman.com/mlkit/pdf/retro.pdf)).
- **Checking each use while running**, as [Vale](https://vale.dev/blog/zero-cost-borrowing-regions-overview) does: 2 to 11% slower.
- **Types that must be used once**, as in [Austral](https://borretti.me/article/introducing-austral): too much to write.
- **Removing overflow checks.** They cost Rust about 3.5% ([USENIX Security 2026](https://mktrm.github.io/files/int_overflow_usenix26.pdf)).
  [Bounds checks](https://par.nsf.gov/servlets/purl/10429295) cost more, because they stop loops from being done in parallel.
- **Sharing one body between types of a generic function**, as [Go](https://go.googlesource.com/proposal/+/master/design/generics-implementation-gcshape.md)
  does, before the size of programs hurts.

## Not looked at enough
Running code while compiling, how Rust finds moves, and formatters ([Wadler](https://homepages.inf.ed.ac.uk/wadler/papers/prettier/prettier.pdf),
[a newer paper](https://arxiv.org/abs/2310.01530)). Also read: [Swift's ownership](https://github.com/swiftlang/swift/blob/main/docs/SIL/Ownership.md),
and [Roc](https://roc-lang.github.io/zulip-export/), which runs programs with mistakes in them until it meets one.
