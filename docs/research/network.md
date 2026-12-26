# The network: what the best do, and what we take

Read on 2026-12-26. **[W]** read whole, **[P]** read in part, **[S]** only a summary of the page, made by a program, **[M]** from memory. Valve's wiki could
not be opened. Our numbers come from `check` with a delay of 100 ms and 2 % of all packets lost, on one computer.

The question: tell many players what thousands of things do, over a line that loses packets, so that nobody waits, nobody sees a jump, and what somebody
sees is what they hit.

## What others do

| Method | Who | Gives | Costs | Take it? |
|---|---|---|---|---|
| The difference from the last world that somebody confirmed | [Quake 3](https://fabiensanglard.net/quake3/network.php) [S] | nothing has to be sent again | one lost part of a large world loses all of it. That was our 10 % | the idea yes, but **for each entity instead of the world** |
| Say which packets arrived, and tell what was lost *as it is by now* | [Tribes](https://www.gamedevs.org/uploads/tribes-networking-model.pdf) [P] | a loss costs only what was in that packet | the server writes down what was in each packet | **yes**, it is the heart of ours |
| Whole entities in each packet, most important first, and importance grows while waiting | [Fiedler, State Synchronization](https://gafferongames.com/post/state_synchronization/) [S], [Unity Netcode](https://docs.unity3d.com/Packages/com.unity.netcode@1.6/manual/ghost-snapshots.html) [S] | a world of any size, and nothing starves | nobody has the whole world of one moment | **yes**, but importance is only how long a thing has waited, so a game says nothing |
| Places in 512ths or 4096ths of a metre | Fiedler, [Snapshot Compression](https://gafferongames.com/post/snapshot_compression/) [S] | few bits | the server has to go on with the rounded value too, or both sides drift apart | **yes**, and the server cannot forget it, see below |
| The author marks each field: how exact, how important, whether at all | Unity [S], [Unreal Iris](https://dev.epicgames.com/documentation/en-us/unreal-engine/introduction-to-iris-in-unreal-engine) [S] | few bits | Unity's manual advises to round by hand where a prediction would differ | no: a forgotten mark is a fault that nobody sees |
| Huffman with a fixed table | Quake 3 [S] | some bytes | the table was made for one game | no |
| Arithmetic coding with chances that are learnt | [Giesen](https://github.com/rygorous/gaffer_net) [S] | about a quarter less than fields packed by hand | time for each bit | **yes**, learnt anew in each packet, so each can be read alone |
| Go back to the world that the shooter saw | [Overwatch 2017](https://gdcvault.com/play/1024001) [S, from a transcript] | what you see is what you hit | old worlds in memory | we had it, now **exact**, see below |

## What we built

**One grid.** Everything with a fraction is a whole number of 12000ths of its unit: 0.08 mm, 17 seconds of an arc. A tick is exactly 200 of them, and each
number with up to three digits after its point stays what it is. The last digits do not cost much, because the coder sends only what changed.

**The server goes on with what it sent.** After each tick `saving.keep` writes the world as numbers and reads it back. So there is no value that a player
cannot have, and nobody has to remember to round.

**Each packet alone.** A packet holds rows, one for each entity: what has changed since a tick at which this player certainly knew it. What the coder learns is
forgotten after each message. A row larger than a packet takes several.

**Who hears what.** The server keeps two ticks for each row and player: until when they know it, and when it was last sent. What changed since is told, the longest
wait first, in at most four packets each time, 30 times a second. When a packet is lost, its rows are simply unknown again. Standing still costs nothing.

**What a player knows, and how old it is,** stands in `Knowledge` in `engine/bridge/rows.zig`: of each entity some ticks at which it is known how it was. Others are seen on
the way from one to the next, 6 ticks in the past. After the last one they stand still. A row that begins to move again also says until when it
stood, or it would glide there from long ago.

## What came out

64 players, two of them over the network, for 8 seconds, before and after:

| | kB/s for each player | lost of what they were told |
|---|---|---|
| `mokaa` | 180 → 50 | 9.7 and 9.3 % → 2.7 and 3.1 % |
| `waha` | 79 → 28 | 5.9 and 5.5 % → 2.5 and 2.3 % |
| `course` | 56 → 14 | 4.6 % → 3.4 and 1.3 % |

In 8 seconds a few packets more or less are chance. Over 20 seconds of `mokaa` it was 7.5 and 8.4 % before, and 2.4 % for both after.

A small game of units that never stand still:

| Units | before | after |
|---|---|---|
| 1000 | 778 kB/s, a third of all worlds lost | 120 kB/s, 1.5 and 2.3 % lost |
| 1650 | nobody can join | – |
| 2200 | does not compile | joined after 0.6 to 0.8 s, 120 kB/s, 1.7 and 2.2 % lost |

At 2200 four packets are not enough for everybody, so each unit is told about 12 times a second instead of 30. On the way between two of them it still
glides. Before, "lost" was a whole world, now it is a row, which is the same question: how much of what was sent never came.

The server needs about 0.08 ms for each player and world in `mokaa`, and 0.16 ms with 2200 units. It was 0.11 before.

## What we do that none of these does

- **No marks at all.** The type of a field says everything: a truth is one bit, a number is a grid, and what never changes costs almost nothing.
- **Rounding cannot be forgotten**, on the server and in what is predicted. Without a blow from somebody else, a player's own prediction is right to the last digit.
- **The server sees others exactly as the player saw them.** Players are told of every second tick and see the way between, so the server looks back at that way too, and
  not at the tick that really was there. Without that, 1.5 % of all answers near others were corrected by 4 to 5 mm.

## Tried or thought through, and left out

- **Another grid for each unit**, such as 16 bits for an angle: about 10 % fewer bytes, for a rule that everybody would have to know.
- **Guess with the speed, send only the error:** more bytes than the plain difference. People turn and stop too often.
- **Importance by distance:** no game needs it yet. It belongs in `told.choose`.

## Where we are weak, plainly

1. **Everybody still receives everything**, also where each enemy is. A changed client sees through walls.
2. **What no other computer reads travels too.** In `mokaa` the thoughts of bots are 20 to 35 % of all bytes.
3. **What changes by less than half a part in each tick stands still:** a thing that creeps at less than 2.5 mm/s does not move.
4. The four packets are fixed. A slow line gets as many as a fast one, and nothing slows down when many are lost.
5. Looked at only on one computer, with delay and loss that were pretended.

## Next, when a game needs it

- **`secret`:** the compiler sees which fields `on view`, and what an `on update` reads of others, can reach. All else needs to travel only to whoever plays it. That closes a leak and saves
  the 20 to 35 %. A field marked `secret` would be a promise that the compiler checks.
- **Hide who cannot be seen:** `told.choose` skips rows that `paths` or a table of what sees what says are out of sight, and starts early enough that nobody pops up.
- **Listen to the line:** fewer packets when many are lost.
