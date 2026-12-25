# The game language, version 0.2

Games are `.game` files in one folder. They compile to Zig:
`bun engine/script/compile.ts <folder> <output folder>` prints `ok`, or every mistake with its place and a hint. Add `--watch` to recompile on change.

All files see each other's top-level names, in any order. A name means one thing: nothing may reuse a name that is
visible there. There are no semicolons, no text values, and comments start with `//`. y is up, and lengths are in metres.

```game
const SPEED: m/s = 5
const GAP: s = 0.5
enum Mood { calm, angry }
controls Keys { fire: left_mouse, space }
struct Look { size: vec3<m>, color: vec3 }
event Hit { damage: number, by: id<Player> }
event Scored {}

fn look(mood: Mood): Look {
  let color = match mood { calm => (0.2, 0.8, 0.2), angry => (0.9, 0.1, 0.1) }
  return Look { size: (0.6, 1.8, 0.6), color: color }
}

entity Player[16] controlled {
  position: vec3<m>
  velocity: vec3<m/s>
  yaw: rad
  score: number
  local wait: s                         // not sent to other computers

  join() {
    position = place(slot)
    if slot == 0 { for i in 0..3 { spawn Dummy { position: (i * 2m, 1, -5) } } }
  }

  update(dt: s) {
    yaw = input.yaw
    let forward = aim(yaw, 0)
    let wish = forward * input.move.y + cross(forward, (0, 1, 0)) * input.move.x
    velocity = (wish.x * SPEED, velocity.y - 20m/s/s * dt, wish.z * SPEED)
    let moved = slide(position, velocity, (0.6, 1.8, 0.6), 0.4, dt)
    position = moved.position
    velocity = moved.velocity
    wait = max(wait - dt, 0)
    if input.fire && wait == 0 { shoot(forward) }
  }

  shoot(direction: vec3) {
    wait = GAP
    var nearest = ray_level(position, direction, 50)
    var target: id<Dummy>? = none
    for d in Dummy {
      if let far = ray_box(position, direction, d.position, (0.6, 1.8, 0.6)) {
        if far < nearest {
          nearest = far
          target = d.id
        }
      }
    }
    if let t = target { send Hit { damage: 40, by: id } to t }
  }

  on Scored() { score += 1 }

  view() {
    if me { camera(position + (0m, 0.7m, 0m), yaw, input.pitch) }
    else { draw_box(position, look(calm).size, yaw, look(calm).color) }
  }
}

entity Dummy[32] {
  position: vec3<m>
  health: number = 100
  mood: Mood

  on Hit(hit) {
    health -= hit.damage
    mood = angry
    if health <= 0 {
      send Scored {} to hit.by
      remove
    }
  }
  view() { draw_box(position, look(mood).size, 0, look(mood).color) }
}

scene Yard {
  place (0, 1, 5)
  block (0, -0.5, 0) size (40, 1, 40) color (0.4, 0.4, 0.3)
  for i in 0..5 { block (8, 0.1 + i * 0.2, i) size (2, 0.2, 1) color (0.5, 0.5, 0.5) }
}
```

## Types and units
- `number`, `bool`, an enum, a struct, `id<Entity>`, `vec2`, `vec3`, and `type?`, which may be `none`.
- Units: `m s kg L N rad`, joined with `*` and `/`: `m/s`, `m/s/s`, `1/s`, `vec3<m>`. In a value the unit touches the number: `9.8m/s/s`, `0.5/s`.
- `*` and `/` combine units. `+ - %` and comparisons need equal units on both sides.
- `0` fits every unit, and `(0, 0, 0)` every vector. Other numbers need their unit, except where a value is first given:
  consts, start values, `let x: m = 3`, arguments, the fields of `Struct { }`, `Event { }` and `spawn`, and scenes.
- Vectors: `(1m, 2m, 3m)`, parts `.x .y .z`, vector `+ -` vector, vector `*` or `/` number. They cannot be compared.

## Top level
- `const NAME: type = value`. The value may use other consts and built-in functions.
- `fn name(a: type): type { }` works only with its parameters and consts. It cannot see entities.
- `struct` and `event` have fields without start values. A literal names every field. An event holds at most 64 bytes.
- `entity Name[64] { }`: at most 64 exist at once (256 if left out). `controlled` after it: place N belongs to player N, up to 64 players.
- `controls Keys { jump: space  crouch: left_ctrl, c }` names the buttons of the game, and the keys that press each. Only one per game.
- `scene`: `place`s to find again, `block`s with center, size and color, and `for`. Everything is known before the game runs. Only one scene for now.

## Entities
- Fields: `name: type` or `name: type = value`. Without a value: 0, false, `none`, the first enum case, or an id that finds nobody.
  Only ids can be optional in a field. All sent fields of all entities, times the most that can exist, must fit in 64 KB.
- Functions use fields and each other by name, in any order: `shoot()`. They cannot call themselves, not even through others.
- The engine calls these: `update(dt: s)` every tick, `on Event(name) { }` after all updates of that tick,
  `view()` for every picture, and `join()` when a player joins (only in `controlled`).
- In `view` nothing can change, and only `view`, or a function it calls, can draw.
- An entity changes only its own fields. To change another, `send Event { } to some_id`. Its entity needs `on Event`.
- `for p in Player { }` visits living entities, with `p.field` and `p.id`. `if let p = Player[some_id] { }` finds one. Both are read-only.
- `spawn Entity { field: value }` makes one. Its first update is in the next tick. If all places are taken, nothing happens. `remove` removes this entity at the end of its update or event.
- Every entity knows `id`, `slot` (its place, from 0) and `me` (is this the local player?). A `controlled` one also has
  `input`: `move: vec2` (x right, y forward), `yaw`, `pitch`, `pick` (the last number key or the mouse wheel, 0 to 8), and a `bool` for each button in `controls`.

## Statements and values
- `let x = value` never changes, `var x = value` can. Both must be used. Parameters cannot change.
- `=  +=  -=`, and `*=  /=` with a plain number. Parts work too: `position.y = 0`.
- `if a { } else if b { } else { }`. As a value: `let x = if a { 1 } else { 2 }`.
- `if let x = optional { } else { }` is the only way to use an optional.
- `match value { case => value, ... }` gives a value and lists every case.
- `for i in 0..10 { }` stops before 10. `break`, `continue`. There is no `while`. A loop goes round at most 1,000,000 times.
- `return`, or `return value` on every path when there is a result type.
- `+ - * / %`, `== != < > <= >=`, `&& || !`. The right side of `%` must be above 0, and the result is never negative.
- Enum cases are written alone: `mood = angry`. Ids and enums are compared with `==` and `!=`.

## A world of blocks
```
blocks Land size (256, 64, 256) {
  sand  color (0.80, 0.62, 0.38) surface sand
  lamp  color (1.00, 0.62, 0.25) surface glass glow 9
  water color (0.05, 0.30, 0.32) surface water
  column(x: number, z: number) {
    layer(0, 20 + noise((x * 0.05, 0, z * 0.05)) * 10, sand)
    layer(20, 24, water)
  }
}
```
- A game can have one. Each block is 1 m. The world's middle is at x 0 and z 0, and its floor at y 0. Each part of `size` is
  32, 64, 96 and so on up to 256.
- `Land` is then an enum of its kinds, and `air` is always one of them. `surface` is how it is drawn: plaster, brick, concrete,
  planks, metal, gravel, soil, tiles, sand, rock, grass, bark, leaves, glass or water. Water has no walls, and at the edge of the
  world it goes on forever. `glow` makes a kind shine.
- `column` builds the world when a match begins, and runs for every x and z. `layer(from, to, kind)` works only there, and fills
  over what was there. It must give the same result on every computer, which it does by itself.
- After that only what players change is sent. `slide` and `ray_level` know about blocks.

| | |
|---|---|
| `block_at(position): Land` | `air` outside the world |
| `ray_block(from, direction, reach): BlockHit?` | the first solid block. `BlockHit` has `distance`, `place`, and `before`: the empty place in front of it |
| `put_block(position, kind)` | changes the world for everyone. Players see it when the server's answer arrives |

## Built-in functions
| | |
|---|---|
| `abs(x) floor(x) min(a, b) max(a, b) clamp(x, low, high)` | keep the unit |
| `approach(from, to, step)` | moves a number or vector toward `to`, by at most `step` |
| `length(v) normalize(v) dot(a, b) cross(a, b)` | `normalize` drops the unit, `dot` and `cross` multiply units |
| `sqrt(number)`, `sin(rad) cos(rad)` | give a number |
| `aim(yaw, pitch): vec3` | the direction looked in. Yaw 0 is along -z and grows to the left, pitch grows upward |
| `slide(position, velocity, size, step_up, dt): Moved` | moves a box through the level. `Moved` has `position`, `velocity`, `grounded` |
| `ray_level(from, direction, reach): m` | distance to the first wall, or `reach` |
| `ray_box(from, direction, center, size): m?` | distance to a box, or `none`. Directions have length 1 |
| `place(n): vec3<m>` | the places of the map or the scene, going round. Only in entities |
| `camera(position, yaw, pitch)`, `draw_box(center, size, yaw, color)` | only for `view`. Colors go from 0 to 1 |
| `draw_box_aimed(center, size, yaw, pitch, color)` | the same, tilted so that its -z side looks along `aim(yaw, pitch)` |
| `clock(): s` | since the match began, the same for everyone. Only in entities |
| `draw_sky(sun_yaw, sun_height, dust)` | only for `view`. Below 0 the sun has set, and the moon stands opposite. `dust` goes from 0, clear, to 1. Without it, a dusty afternoon |
| `draw_ground(color)` | only for `view`. The colour below the horizon, where nothing is built: ground or sea. Without it, sand |
| `draw_panel(center, size, color)` | only for `view`. A flat rectangle on the screen. The middle is `(0, 0)`, the screen is 1 high, and y grows upward |
| `noise(point: vec3): number` | smooth random hills from 0 to 1, about one unit wide, always the same for the same point |
| `characters(): number` | how many character models were loaded with `--characters`. Only for `view` |
| `draw_character(model, feet, yaw, pitch, velocity, grounded, bent, lying)` | only for `view`. The engine moves its bones, hair and face. `bent` says how far the knees are bent and `lying` how far it lies on the ground, from 0 to 1 |
| `character_holds(begin, right_hand, left_hand)` | the character drawn last holds something long that begins there and goes along its `aim(yaw, pitch)`, with each hand that far along it |

## The Zig it makes
Each `.game` file becomes a `.zig` file with the same names, and `game.zig` lists them all. The functions generated code
calls are in `engine/runtime/kit.zig` and in `Context` in `engine/runtime/play.zig`. If there is any mistake, no file is written.
Test the compiler with `bun engine/script/testing/run.ts`.
