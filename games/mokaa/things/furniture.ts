// Furniture of wood and steel. It stands on the ground around zero and looks ahead, which is toward -z.
import type { Look } from "../../../engine/scene/authoring/shapes.ts";
import { lying, Thing } from "../../../engine/scene/authoring/thing.ts";
import { cross, length, subtract, unit, type Vector2, type Vector3 } from "../../../engine/scene/authoring/vectors.ts";
import { BLACK_IRON, BRASS } from "./looks.ts";

/** Width, height and depth. */
export type Size = [number, number, number];

interface Cut {
  bevel?: number;
  dye?: number;
  taper?: number;
}

const SIDES = [-1, 1];

/** A box from one corner to the other. Its grain runs along the longest side. */
function block(thing: Thing, low: Vector3, high: Vector3, look: Look, cut: Cut = {}): void {
  const [wide, tall, deep] = subtract(high, low);
  const middle = high.map((value, axis) => (value + low[axis]!) / 2) as Vector3;
  const dyed = { dye: thing.between(0.7, 0.82), ...cut };
  if (tall >= wide && tall >= deep) thing.board({ wide, thick: deep, long: tall }, lying(middle, [0, 0, 1], [0, 1, 0]), look, dyed);
  else if (wide >= deep) thing.board({ wide: deep, thick: tall, long: wide }, lying(middle, [0, 1, 0], [1, 0, 0]), look, dyed);
  else thing.board({ wide, thick: tall, long: deep }, lying(middle, [0, 1, 0], [0, 0, -1]), look, dyed);
}

/** A leg or a rail from one place to another, as thick as it is wide. */
function bar(thing: Thing, from: Vector3, to: Vector3, thick: number, look: Look, cut: Cut = {}): void {
  const way = subtract(to, from);
  const ahead = unit(way);
  const right = unit(cross(ahead, Math.abs(ahead[2]) > 0.9 ? [0, 1, 0] : [0, 0, 1]));
  const middle = from.map((value, axis) => (value + to[axis]!) / 2) as Vector3;
  const dyed = { dye: thing.between(0.66, 0.8), ...cut };
  thing.board({ wide: thick, thick, long: length(way) }, lying(middle, cross(right, ahead), ahead), look, dyed);
}

/** Cloth over something soft: round at all edges. */
function cushion(thing: Thing, low: Vector3, high: Vector3, look: Look, dye = 0.8): void {
  const least = Math.min(...subtract(high, low));
  block(thing, low, high, look, { bevel: least * 0.3, dye });
}

export interface Chair {
  wide: number;
  /** How far the seat reaches ahead, and its back legs behind it. */
  ahead: number;
  behind: number;
  /** How far the back leans over that. */
  lean: number;
  seat: number;
  high: number;
  back: "rail" | "slats" | "panel";
  isRound?: boolean;
  /** What lies on the seat. */
  cloth?: Look;
}

export function chair(form: Chair, look: Look, seed: number): Thing {
  const { wide, ahead, behind, lean, seat, high, back, isRound = false, cloth } = form;
  const thing = new Thing(seed);
  const [x, front, rear] = [wide / 2 - 0.022, 0.03 - ahead, behind - 0.02];
  const leaning = (y: number) => rear + (lean * (y - seat)) / (high - seat);

  for (const side of SIDES) {
    bar(thing, [side * x, 0, front], [side * x, seat - 0.02, front], 0.03, look, { taper: 1.3 });
    bar(thing, [side * x, 0, rear + 0.03], [side * x, seat, rear], 0.032, look, { taper: 1.2 });
    bar(thing, [side * x, seat - 0.01, rear], [side * x, high - 0.02, leaning(high - 0.02)], 0.036, look, { taper: 0.8 });
    bar(thing, [side * x, seat * 0.42, front], [side * x, seat * 0.42, rear + 0.015], 0.02, look);
    bar(thing, [side * x, seat - 0.055, front], [side * x, seat - 0.055, rear], 0.03, look);
  }
  for (const z of [front, rear]) bar(thing, [-x, seat - 0.055, z], [x, seat - 0.055, z], 0.03, look);
  bar(thing, [-x, seat * 0.42, (front + rear) / 2], [x, seat * 0.42, (front + rear) / 2], 0.02, look);

  if (isRound) roundSeat(thing, look, wide / 2, seat, (behind - ahead) / 2);
  else block(thing, [-wide / 2, seat - 0.028, -ahead], [wide / 2, seat, behind], look, { bevel: 0.008 });
  if (cloth) cushion(thing, [-wide / 2 + 0.015, seat - 0.004, 0.015 - ahead], [wide / 2 - 0.015, seat + 0.045, behind - 0.035], cloth);

  const rail = (y: number, tall: number) => {
    const [at, up]: Vector3[] = [[0, y, leaning(y)], unit([0, 1, lean / (high - seat)])];
    thing.board({ wide: tall, thick: 0.018, long: wide }, lying(at!, cross(up!, [1, 0, 0]), [1, 0, 0]), look, { bevel: 0.006, dye: 0.8 });
  };
  rail(high - 0.055, 0.1);
  if (back === "rail") return thing;

  const low = seat + 0.1;
  rail(low, 0.035);
  const between = (from: number, to: number, count: number, wideEach: number) => {
    for (let i = 0; i < count; i++) {
      const at = from + ((i + 0.5) * (to - from)) / count;
      const [start, end]: Vector3[] = [
        [at, low, leaning(low)],
        [at, high - 0.08, leaning(high - 0.08)],
      ];
      const way = unit(subtract(end!, start!));
      const middle = start!.map((value, axis) => (value + end![axis]!) / 2) as Vector3;
      const size = { wide: wideEach, thick: 0.011, long: length(subtract(end!, start!)) };
      thing.board(size, lying(middle, cross([1, 0, 0], way), way), look, { dye: thing.between(0.68, 0.82) });
    }
  };
  if (back === "slats") between(-x * 0.8, x * 0.8, 4, 0.03);
  else between(-0.001, 0.001, 1, wide * 0.62);
  return thing;
}

function roundSeat(thing: Thing, look: Look, far: number, high: number, middle: number): void {
  const outline: Vector2[] = [
    [far - 0.02, -0.034],
    [far - 0.004, -0.03],
    [far, -0.018],
    [far - 0.004, -0.005],
    [far - 0.02, 0],
  ];
  const upward = lying([0, high, middle], [0, 0, 1], [0, 1, 0]);
  thing.turned(outline, upward, look, { around: 28, dye: 0.8 });
  thing.disc(far - 0.02, upward, look, { around: 28, dye: 0.8 });
}

/** Boards on four legs. With a `rail` the legs are also joined near the ground. */
export function table([wide, high, deep]: Size, look: Look, seed: number, { apron = 0.13, leg = 0.065, hasRail = false } = {}): Thing {
  const thing = new Thing(seed);
  const count = Math.max(2, Math.round(deep / 0.17));
  const each = deep / count;
  for (let i = 0; i < count; i++) {
    const z = i * each - deep / 2;
    const dye = thing.between(0.68, 0.86);
    block(thing, [-wide / 2, high - 0.032, z + 0.0008], [wide / 2, high - thing.between(0, 0.0012), z + each - 0.0008], look, { dye });
  }

  const [x, z] = [wide / 2 - 0.05 - leg / 2, deep / 2 - 0.05 - leg / 2];
  for (const side of SIDES) {
    for (const end of SIDES) bar(thing, [side * x, 0, end * z], [side * x, high - 0.032, end * z], leg * 0.72, look, { taper: 1.4 });
    block(thing, [-x, high - 0.032 - apron, side * z - 0.011], [x, high - 0.032, side * z + 0.011], look);
    block(thing, [side * x - 0.011, high - 0.032 - apron, -z], [side * x + 0.011, high - 0.032, z], look);
    if (hasRail) bar(thing, [side * x, 0.16, -z], [side * x, 0.16, z], 0.04, look);
  }
  if (hasRail) bar(thing, [-x, 0.16, 0], [x, 0.16, 0], 0.04, look);
  return thing;
}

/** A board on legs that cross each other. */
export function bench([wide, high, deep]: Size, look: Look, seed: number): Thing {
  const thing = new Thing(seed);
  for (const [from, to] of [
    [-deep / 2, -0.002],
    [0.002, deep / 2],
  ] as Vector2[]) {
    block(thing, [-wide / 2, high - 0.04, from], [wide / 2, high, to], look, { bevel: 0.005 });
  }
  for (const side of SIDES) {
    const x = side * (wide / 2 - 0.12);
    for (const lean of SIDES) {
      const z = lean * deep * 0.42;
      bar(thing, [x + lean * 0.022, 0, z], [x + lean * 0.022, high - 0.04, -z], 0.045, look);
    }
  }
  bar(thing, [0.12 - wide / 2, high * 0.45, 0], [wide / 2 - 0.12, high * 0.45, 0], 0.04, look);
  return thing;
}

/** What is in one column of a chest, from below: so many drawers, a door, a hole for legs or open shelves. */
export type Column = { share: number; front: "drawers" | "door" | "nothing" | "shelves"; count?: number };

interface Chest {
  look: Look;
  columns: Column[];
  /** How high it stands above the ground. */
  foot?: number;
  /** How far its upper board reaches over it. */
  over?: number;
  handles?: Look;
}

/** Wardrobes, dressers and desks. Fronts lie a little behind the edges around them. */
export function chest([wide, high, deep]: Size, form: Chest, seed: number): Thing {
  const { look, columns, foot = 0.09, over = 0.02, handles = BRASS } = form;
  const thing = new Thing(seed);
  const [half, front, back] = [wide / 2 - over, over - deep / 2, deep / 2];
  const board = 0.022;
  const top = high - 0.03;

  block(thing, [-wide / 2, top, -deep / 2], [wide / 2, high, back], look, { bevel: 0.007 });
  for (const side of SIDES) {
    for (const z of [front + 0.03, back - 0.03])
      bar(thing, [side * (half - 0.03), 0, z], [side * (half - 0.03), foot, z], 0.05, look, { taper: 1.25 });
  }
  block(thing, [-half, foot, back - 0.012], [half, top, back], look, { dye: 0.45 });

  const all = columns.reduce((sum, { share }) => sum + share, 0);
  let left = -half;
  for (const column of columns) {
    const right = left + (column.share / all) * 2 * half;
    if (column.front !== "nothing") {
      for (const x of [left, right - board]) block(thing, [x, foot, front], [x + board, top, back - 0.012], look);
      block(thing, [left + board, foot, front], [right - board, foot + board, back - 0.012], look);
      fill(thing, form.look, handles, column, [left + board, right - board], [foot + board, top], [front, back - 0.012]);
    }
    left = right;
  }
  return thing;
}

function fill(
  thing: Thing,
  look: Look,
  handles: Look,
  column: Column,
  [left, right]: Vector2,
  [low, top]: Vector2,
  [front, back]: Vector2,
): void {
  const count = column.count ?? 1;
  const each = (top - low) / count;
  const z = front + 0.004;
  for (let row = 0; row < count; row++) {
    const [from, to] = [low + row * each, low + (row + 1) * each];
    if (row > 0) block(thing, [left, from - 0.009, front], [right, from + 0.009, column.front === "shelves" ? back : front + 0.05], look);
    if (column.front === "drawers") {
      drawer(thing, look, [left + 0.002, right - 0.002], [from + 0.011, to - 0.011], z);
      const pull: Vector3 = [(left + right) / 2, (from + to) / 2, z];
      if (right - left > 0.7) for (const side of SIDES) handle(thing, handles, [pull[0] + side * (right - left) * 0.27, pull[1], z]);
      else handle(thing, handles, pull);
    }
  }
  if (column.front === "door") {
    panelled(thing, look, [left + 0.002, right - 0.002], [low + 0.003, top - 0.003], z);
    knob(thing, handles, [right - 0.035, (low + top) / 2, z]);
  }
}

function drawer(thing: Thing, look: Look, [left, right]: Vector2, [low, high]: Vector2, z: number): void {
  block(thing, [left, low, z], [right, high, z + 0.02], look, { bevel: 0.005, dye: thing.between(0.72, 0.9) });
}

/** A frame around a thinner board. */
function panelled(thing: Thing, look: Look, [left, right]: Vector2, [low, high]: Vector2, z: number): void {
  const frame = Math.min(0.07, (right - left) * 0.2);
  for (const x of [left, right - frame]) block(thing, [x, low, z], [x + frame, high, z + 0.022], look);
  for (const y of [low, high - frame]) block(thing, [left + frame, y, z], [right - frame, y + frame, z + 0.022], look);
  block(thing, [left + frame, low + frame, z + 0.01], [right - frame, high - frame, z + 0.02], look, { dye: 0.72 });
  const inside = frame + 0.03;
  block(thing, [left + inside, low + inside, z + 0.004], [right - inside, high - inside, z + 0.014], look, { bevel: 0.005, dye: 0.84 });
}

/** A bow that hangs from two small plates. */
function handle(thing: Thing, look: Look, [x, y, z]: Vector3): void {
  for (const side of SIDES) button(thing, look, [x + side * 0.038, y + 0.008, z], 0.011);
  const bow = [-1, -0.8, -0.4, 0, 0.4, 0.8, 1].map((at): Vector3 => [x + at * 0.038, y + 0.008 - 0.018 * (1 - at ** 4), z - 0.012]);
  thing.rod(bow, 0.0032, look);
}

function knob(thing: Thing, look: Look, at: Vector3): void {
  button(thing, look, at, 0.014);
}

function button(thing: Thing, look: Look, at: Vector3, far: number): void {
  const outline: Vector2[] = [
    [far * 0.8, 0],
    [far * 0.5, far * 0.4],
    [far, far * 0.9],
    [far * 0.7, far * 1.4],
    [0, far * 1.5],
  ];
  thing.turned(outline, lying(at, [0, 1, 0], [0, 0, -1]), look, { around: 12 });
}

/** Of sheet steel, with slits for air, or with drawers that have a frame for a label. */
export function steelCabinet([wide, high, deep]: Size, look: Look, seed: number, drawers: number): Thing {
  const thing = new Thing(seed);
  const [half, front] = [wide / 2, -deep / 2];
  block(thing, [-half, 0, front + 0.004], [half, high, deep / 2], look, { bevel: 0.006, dye: 0.75 });

  if (drawers === 0) {
    block(thing, [0.012 - half, 0.05, front - 0.004], [half - 0.012, high - 0.012, front + 0.01], look, { bevel: 0.004, dye: 0.8 });
    for (let slit = 0; slit < 5; slit++) {
      const y = high - 0.16 - slit * 0.035;
      const at: Vector3 = [0, y, front - 0.006];
      thing.board({ wide: 0.02, thick: 0.004, long: wide * 0.6 }, lying(at, unit([0, 0.5, -1]), [1, 0, 0]), look, {
        bevel: 0.001,
        dye: 0.7,
      });
      block(thing, [-wide * 0.3, y - 0.014, front - 0.0045], [wide * 0.3, y - 0.007, front], BLACK_IRON, { bevel: 0.0005, dye: 0.15 });
    }
    thing.rod(
      [
        [half - 0.06, high * 0.5, front - 0.004],
        [half - 0.06, high * 0.5, front - 0.03],
        [half - 0.06, high * 0.42, front - 0.03],
        [half - 0.06, high * 0.42, front - 0.004],
      ],
      0.006,
      BLACK_IRON,
    );
    return thing;
  }

  const each = (high - 0.06) / drawers;
  for (let row = 0; row < drawers; row++) {
    const y = 0.05 + row * each;
    block(thing, [0.015 - half, y + 0.004, front - 0.008], [half - 0.015, y + each - 0.004, front + 0.01], look, { bevel: 0.004 });
    handle(thing, BLACK_IRON, [0, y + each * 0.42, front - 0.008]);
    block(thing, [-0.045, y + each * 0.62, front - 0.011], [0.045, y + each * 0.62 + 0.04, front - 0.006], BRASS, {
      bevel: 0.001,
      dye: 0.6,
    });
  }
  return thing;
}

/** Something to sleep on: how it is framed, how high one lies, and what lies on it. */
interface Bed {
  look: Look;
  isSteel: boolean;
  /** Heights of the upper side of what one lies on. */
  beds: number[];
  headHigh: number;
  footHigh: number;
  blanket: Look;
  pillow: Look;
  pillows: number;
}

/** One lies along it, with the feet ahead. */
export function bed([wide, , deep]: Size, form: Bed, seed: number): Thing {
  const { look, isSteel, beds, headHigh, footHigh, blanket, pillow, pillows } = form;
  const thing = new Thing(seed);
  const post = isSteel ? 0.035 : 0.075;
  const [half, foot, head] = [wide / 2, -deep / 2, deep / 2];
  const lowest = beds[0]! - 0.2;

  for (const [z, high] of [
    [foot, footHigh],
    [head - post, headHigh],
  ] as Vector2[]) {
    for (const side of SIDES) {
      const x = side * (half - post / 2);
      if (isSteel)
        thing.rod(
          [
            [x, 0, z + post / 2],
            [x, high, z + post / 2],
          ],
          post / 2,
          look,
          14,
        );
      else bar(thing, [x, 0, z + post / 2], [x, high, z + post / 2], post, look);
    }
    if (isSteel) {
      for (const y of [high - 0.02, (high + lowest) / 2])
        thing.rod(
          [
            [-half + post / 2, y, z + post / 2],
            [half - post / 2, y, z + post / 2],
          ],
          0.012,
          look,
          10,
        );
      for (let i = 1; i < 6; i++) {
        const x = -half + (i / 6) * wide;
        thing.rod(
          [
            [x, lowest, z + post / 2],
            [x, high - 0.02, z + post / 2],
          ],
          0.007,
          look,
        );
      }
    } else {
      panelled(thing, look, [-half + post, half - post], [lowest, high - 0.05], z + post * 0.35);
      block(thing, [-half + 0.01, high - 0.05, z + 0.005], [half - 0.01, high, z + post - 0.005], look, { bevel: 0.012 });
    }
  }

  for (const high of beds) {
    for (const side of SIDES) {
      const x = side * (half - 0.03);
      block(thing, [x - 0.015, high - 0.24, foot + post], [x + 0.015, high - 0.11, head - post], look);
    }
    lyingOn(thing, [wide - 0.08, high], [foot + post + 0.01, head - post - 0.01], { blanket, pillow, pillows });
  }
  return thing;
}

function lyingOn(thing: Thing, [wide, high]: Vector2, [foot, head]: Vector2, form: Pick<Bed, "blanket" | "pillow" | "pillows">): void {
  cushion(thing, [-wide / 2, high - 0.17, foot], [wide / 2, high - 0.02, head], form.pillow, 0.75);
  drape(thing, form.blanket, wide, high, [foot + 0.01, head - 0.5]);
  const each = (wide - 0.06) / form.pillows;
  for (let i = 0; i < form.pillows; i++) {
    const x = -wide / 2 + 0.03 + (i + 0.5) * each;
    pillowAt(thing, form.pillow, [x, high - 0.03, head - 0.24], [Math.min(each * 0.92, 0.72), 0.13, 0.4]);
  }
}

/** A blanket with folds, that hangs down at both sides. */
function drape(thing: Thing, look: Look, wide: number, high: number, [foot, head]: Vector2): void {
  const [around, along] = [26, 22];
  const hangs = 0.16;
  const all = wide + 2 * hangs;
  const waves = Array.from({ length: 6 }, () => [thing.between(2, 9), thing.between(2, 9), thing.between(0, 6), thing.between(0.4, 1)]);
  const lines = Array.from({ length: around + 1 }, (_, line) =>
    Array.from({ length: along + 1 }, (_, step): Vector3 => {
      const across = (line / around - 0.5) * all;
      const z = head + (foot - head) * (step / along);
      const fold = waves.reduce((sum, [a, b, c, d]) => sum + d! * Math.sin(across * a! + z * b! + c!), 0) / 6;
      const over = Math.abs(across) - (wide / 2 - 0.02);
      if (over <= 0) return [across, high + 0.008 + 0.022 * fold, z];
      const bend = Math.min(over / 0.05, 1);
      return [Math.sign(across) * (wide / 2 + 0.012 * bend + 0.012 * fold * bend), high + 0.008 + 0.022 * fold * (1 - bend) - over, z];
    }),
  );
  thing.sheet(lines, look, (line, step) => [(line / around) * all, (step / along) * (head - foot)], 0.8);
}

/** Thick in the middle, and thin with four corners at its edge. */
function pillowAt(thing: Thing, look: Look, [x, y, z]: Vector3, [wide, high, deep]: Size): void {
  const steps = 10;
  const lines = Array.from({ length: steps + 1 }, (_, line) =>
    Array.from({ length: steps + 1 }, (_, step): Vector3 => {
      const [a, b] = [(2 * line) / steps - 1, (2 * step) / steps - 1];
      const full = Math.sqrt(Math.max(0, (1 - a ** 4) * (1 - b ** 4)));
      const pinched = 1 - 0.07 * (1 - Math.min(a * a, b * b)) * Math.max(a * a, b * b);
      const dent = 0.25 * Math.exp(-6 * (a * a + b * b));
      return [x + (a * pinched * wide) / 2, y + high * (0.15 + 0.85 * full * (1 - dent)), z - (b * pinched * deep) / 2];
    }),
  );
  thing.sheet(lines, look, (line, step) => [(line / steps) * wide, (step / steps) * deep], 0.95);
}

/** Canvas over a frame that can be folded. */
export function cot([wide, high, deep]: Size, look: Look, canvas: Look, seed: number): Thing {
  const thing = new Thing(seed);
  const x = wide / 2 - 0.018;
  for (const side of SIDES) bar(thing, [side * x, high - 0.02, -deep / 2], [side * x, high - 0.02, deep / 2], 0.034, look);
  for (const z of [0.03 - deep / 2, 0, deep / 2 - 0.03]) {
    for (const side of SIDES) bar(thing, [side * x, 0, z + side * 0.017], [-side * x, high - 0.03, z + side * 0.017], 0.032, look);
  }
  const lines = Array.from({ length: 11 }, (_, line) =>
    Array.from({ length: 13 }, (_, step): Vector3 => {
      const [across, along] = [line / 5 - 1, 1 - step / 6];
      const sag = 0.035 * (1 - across * across) * (1 - along ** 6);
      return [across * (x + 0.02), high + 0.001 - sag, (along * deep) / 2];
    }),
  );
  thing.sheet(lines, canvas, (line, step) => [(line / 10) * wide, (step / 12) * deep], 0.85);
  return thing;
}

/** A seat with a back and arms, all of it covered with cloth. */
export function armchair([wide, high, deep]: Size, seat: number, cloth: Look, wood: Look, seed: number): Thing {
  const thing = new Thing(seed);
  const [half, front, back] = [wide / 2, -deep / 2, deep / 2];
  const arm = wide > 1 ? 0.15 : 0.11;
  for (const side of SIDES) {
    for (const z of [front + 0.06, back - 0.09])
      bar(thing, [side * (half - 0.07), 0, z], [side * (half - 0.07), 0.14, z], 0.04, wood, { taper: 1.4 });
    cushion(thing, [side > 0 ? half - arm : -half, 0.13, front + 0.03], [side > 0 ? half : arm - half, seat + 0.2, back - 0.05], cloth);
  }
  cushion(thing, [0.04 - half, 0.12, front + 0.02], [half - 0.04, seat - 0.12, back - 0.06], cloth, 0.7);
  cushion(thing, [0.03 - half, 0.13, back - 0.2], [half - 0.03, high, back], cloth);

  const count = wide > 1 ? 2 : 1;
  const each = (wide - 2 * arm) / count;
  for (let i = 0; i < count; i++) {
    const left = arm - half + i * each;
    cushion(thing, [left + 0.004, seat - 0.13, front], [left + each - 0.004, seat + 0.01, back - 0.18], cloth, 0.86);
    cushion(thing, [left + 0.01, seat, back - 0.29], [left + each - 0.01, high - 0.06, back - 0.15], cloth, 0.86);
  }
  return thing;
}

/** Without arms, and high: legs, a thick seat and a covered back that leans. */
export function coveredChair([wide, high, deep]: Size, seat: number, cloth: Look, wood: Look, seed: number): Thing {
  const thing = new Thing(seed);
  const [half, front, back] = [wide / 2, -deep / 2, deep / 2];
  const rear = back - 0.2;
  for (const side of SIDES) {
    bar(thing, [side * (half - 0.09), 0, front + 0.06], [side * (half - 0.09), seat - 0.17, front + 0.06], 0.04, wood, { taper: 1.4 });
    bar(thing, [side * (half - 0.09), 0, rear + 0.05], [side * (half - 0.09), seat - 0.17, rear - 0.02], 0.04, wood, { taper: 1.4 });
  }
  cushion(thing, [0.04 - half, seat - 0.2, front], [half - 0.04, seat, rear + 0.05], cloth);

  const lean = unit([0, high - seat, 0.17]);
  const middle: Vector3 = [0, (seat - 0.14 + high) / 2, rear + 0.05];
  const size = { wide: wide - 0.04, thick: 0.12, long: high - seat + 0.12 };
  thing.board(size, lying(middle, cross([1, 0, 0], lean), lean), cloth, { bevel: 0.04, dye: 0.8, taper: 1.05 });
  return thing;
}

export function stool([wide, high]: Vector2, look: Look, seed: number, cloth?: Look): Thing {
  const thing = new Thing(seed);
  const x = wide / 2 - 0.035;
  const top = cloth ? high - 0.09 : high;
  block(thing, [-wide / 2, top - 0.035, -wide / 2], [wide / 2, top, wide / 2], look, { bevel: 0.007 });
  if (cloth) cushion(thing, [0.005 - wide / 2, top - 0.005, 0.005 - wide / 2], [wide / 2 - 0.005, high, wide / 2 - 0.005], cloth);
  for (const side of SIDES) {
    for (const end of SIDES)
      bar(thing, [side * x * 1.05, 0, end * x * 1.05], [side * x, top - 0.03, end * x], 0.034, look, { taper: 1.15 });
    bar(thing, [side * x, high * 0.4, -x], [side * x, high * 0.4, x], 0.022, look);
    bar(thing, [-x, top - 0.055, side * x], [x, top - 0.055, side * x], 0.03, look);
  }
  bar(thing, [-x, high * 0.4, 0], [x, high * 0.4, 0], 0.022, look);
  return thing;
}
