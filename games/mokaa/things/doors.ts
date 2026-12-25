// Doors and shutters, alike on both sides. They stand on the ground around zero and look ahead, with their hinges on the left.
import type { Look } from "../../../engine/scene/authoring/shapes.ts";
import { lying, Thing } from "../../../engine/scene/authoring/thing.ts";
import type { Vector2, Vector3 } from "../../../engine/scene/authoring/vectors.ts";
import { BLACK_IRON, BRASS, DARK_ROOM } from "./looks.ts";

/** Width, height and thickness. */
export type Size = [number, number, number];

/** Panels beside each other, from one height to another as shares of all of it. The first row is the lowest. */
interface Row {
  from: number;
  to: number;
  columns: number;
  filling?: "raised" | "planks" | "glass";
}

const STILE = 0.11;
const SIDES = [-1, 1];

/** Upright planks with nothing around them, held by two iron bands that are also its hinges. */
export function plankDoor([wide, high, thick]: Size, look: Look, seed: number): Thing {
  const thing = new Thing(seed);
  planks(thing, look, [-wide / 2, wide / 2], [0.004, high - 0.004], thick * 0.8);

  for (const y of [high * 0.16, high * 0.82]) {
    for (const side of SIDES) {
      const at: Vector3 = [-wide * 0.06, y, side * thick * 0.4];
      thing.board({ wide: 0.05, thick: thick * 0.12, long: wide * 0.84 }, lying(at, [0, 0, side], [1, 0, 0]), BLACK_IRON, {
        bevel: 0.0015,
      });
      for (const share of [0.12, 0.36, 0.6, 0.84]) stud(thing, [-wide * 0.48 + share * wide * 0.84, y, side * thick * 0.46], side, 0.011);
    }
  }
  ringHandle(thing, [wide / 2 - 0.1, high * 0.43], thick);
  return dirty(thing);
}

/** A frame with panels in it. */
export function panelDoor(size: Size, look: Look, rows: Row[], seed: number, { hasStuds = false } = {}): Thing {
  const [wide, high, thick] = size;
  const thing = new Thing(seed);
  const [left, right] = [-wide / 2 + STILE, wide / 2 - STILE];
  for (const side of SIDES) upright(thing, look, side * (wide / 2 - STILE / 2), [0, high], STILE, thick);

  const edges = [0, ...rows.flatMap(({ from, to }) => [from, to]), 1].map(share => share * high);
  for (let i = 0; i < edges.length; i += 2)
    across(thing, look, [left, right], (edges[i]! + edges[i + 1]!) / 2, edges[i + 1]! - edges[i]!, thick);

  for (const { from, to, columns, filling = "raised" } of rows) {
    const each = (right - left) / columns;
    const between: Vector2 = [from * high, to * high];
    for (let column = 0; column < columns; column++) {
      const x: Vector2 = [left + column * each, left + (column + 1) * each];
      if (column > 0) upright(thing, look, x[0], between, 0.07, thick);
      const inside: Vector2 = [x[0] + (column > 0 ? 0.035 : 0), x[1] - (column + 1 < columns ? 0.035 : 0)];
      if (filling === "raised") raised(thing, look, inside, between, thick);
      if (filling === "planks") planks(thing, look, inside, between, thick * 0.4);
      if (filling === "glass") pane(thing, inside, between);
      if (hasStuds) studs(thing, inside, between, thick * 0.32);
    }
  }
  hinges(thing, size);
  knob(thing, [wide / 2 - STILE / 2, high * 0.44], thick);
  return dirty(thing);
}

/** A plate of steel with a rim, a slit to look through and levers that press it shut. */
export function steelDoor(size: Size, look: Look, seed: number): Thing {
  const [wide, high, thick] = size;
  const thing = new Thing(seed);
  const middle = high / 2;
  thing.board({ wide, thick: thick * 0.6, long: high }, lying([0, middle, 0], [0, 0, 1], [0, 1, 0]), look, { bevel: 0.004, dye: 0.8 });

  for (const side of SIDES) {
    for (const x of SIDES) upright(thing, look, x * (wide / 2 - 0.03), [0, high], 0.06, thick, side);
    for (const y of [0.03, middle, high - 0.03]) across(thing, look, [-wide / 2 + 0.06, wide / 2 - 0.06], y, 0.06, thick, side);
    for (const y of [0.03, high * 0.25, middle, high * 0.75, high - 0.03]) {
      for (const x of SIDES) stud(thing, [x * (wide / 2 - 0.03), y, side * thick * 0.5], side, 0.013);
    }

    const slit: Vector3 = [0, high * 0.76, side * thick * 0.32];
    const out: Vector3 = [0, 0, side];
    thing.board({ wide: 0.13, thick: 0.02, long: 0.28 }, lying(slit, out, [1, 0, 0]), look, { bevel: 0.005 });
    thing.board({ wide: 0.05, thick: 0.004, long: 0.18 }, lying([0, slit[1], slit[2] + side * 0.01], out, [1, 0, 0]), BLACK_IRON, {
      dye: 0.2,
    });
    for (const y of [high * 0.3, high * 0.62]) lever(thing, [wide / 2 - 0.05, y, side * thick * 0.5], side);
  }
  hinges(thing, size);
  return dirty(thing);
}

/** One leaf with slats, or two if it is too wide for one. */
export function shutter([wide, high, thick]: Size, look: Look, seed: number): Thing {
  const thing = new Thing(seed);
  const leaves = wide > 0.95 ? 2 : 1;
  const each = wide / leaves;
  for (let leaf = 0; leaf < leaves; leaf++) shutterLeaf(thing, look, (leaf + 0.5) * each - wide / 2, [each - 0.004, high, thick]);
  return thing;
}

function shutterLeaf(thing: Thing, look: Look, middle: number, [wide, high, thick]: Size): void {
  const frame = Math.min(0.06, wide * 0.16);
  for (const side of SIDES) upright(thing, look, middle + side * (wide / 2 - frame / 2), [0, high], frame, thick);
  const [left, right] = [middle - wide / 2 + frame, middle + wide / 2 - frame];
  const rails = high > 1.2 ? [0.04, high * 0.45, high - 0.04] : [0.04, high - 0.04];
  for (const y of rails) across(thing, look, [left, right], y, 0.08, thick);

  rails.slice(1).forEach((upper, i) => {
    const [from, to] = [rails[i]! + 0.04, upper - 0.04];
    const count = Math.round((to - from) / 0.05);
    for (let slat = 0; slat < count; slat++) {
      const y = from + ((slat + 0.5) * (to - from)) / count;
      const lean = 0.62 + thing.between(-0.05, 0.05);
      const size = { wide: 0.055, thick: 0.007, long: right - left };
      const up: Vector3 = [0, Math.cos(lean), Math.sin(lean) * -1];
      thing.board(size, lying([(left + right) / 2, y, 0], up, [1, 0, 0]), look, { dye: thing.between(0.62, 0.85), bevel: 0.0015 });
    }
  });
}

/** Where only one `side` is seen it is a rim, and thinner. */
export function upright(thing: Thing, look: Look, x: number, [low, high]: Vector2, wide: number, thick: number, side = 0): void {
  piece(thing, look, [x, (low + high) / 2], { wide, long: high - low }, [0, 1, 0], thick, side);
}

export function across(thing: Thing, look: Look, [left, right]: Vector2, y: number, wide: number, thick: number, side = 0): void {
  piece(thing, look, [(left + right) / 2, y], { wide, long: right - left }, [1, 0, 0], thick, side);
}

function piece(
  thing: Thing,
  look: Look,
  [x, y]: Vector2,
  size: { wide: number; long: number },
  along: Vector3,
  thick: number,
  side: number,
): void {
  const [own, z] = side === 0 ? [thick, 0] : [thick * 0.2, side * thick * 0.4];
  thing.board({ ...size, thick: own }, lying([x, y, z], [0, 0, 1], along), look, { bevel: 0.003, dye: thing.between(0.68, 0.82) });
}

function planks(thing: Thing, look: Look, [left, right]: Vector2, [low, high]: Vector2, thick: number): void {
  const count = Math.max(1, Math.round((right - left) / 0.14));
  const each = (right - left) / count;
  for (let i = 0; i < count; i++) {
    const at: Vector3 = [left + (i + 0.5) * each, (low + high) / 2, 0];
    const size = { wide: each - thing.between(0.001, 0.003), thick: thick - thing.between(0, 0.003), long: high - low };
    thing.board(size, lying(at, [0, 0, 1], [0, 1, 0]), look, { dye: thing.between(0.6, 0.82), bevel: 0.003 });
  }
}

/** Thin where it goes into the frame, and thicker inside of that. */
function raised(thing: Thing, look: Look, [left, right]: Vector2, [low, high]: Vector2, thick: number): void {
  const at: Vector3 = [(left + right) / 2, (low + high) / 2, 0];
  const place = lying(at, [0, 0, 1], [0, 1, 0]);
  const [wide, long] = [right - left, high - low];
  const dye = thing.between(0.62, 0.78);
  thing.board({ wide, long, thick: thick * 0.3 }, place, look, { dye: dye * 0.85, bevel: 0.001 });
  thing.board({ wide: wide - 0.07, long: long - 0.07, thick: thick * 0.64 }, place, look, { dye, bevel: Math.min(0.02, thick * 0.17) });
}

function pane(thing: Thing, [left, right]: Vector2, [low, high]: Vector2): void {
  const place = lying([(left + right) / 2, (low + high) / 2, 0], [0, 0, 1], [0, 1, 0]);
  thing.board({ wide: right - left, long: high - low, thick: 0.005 }, place, DARK_ROOM, { bevel: 0.001 });
}

function studs(thing: Thing, [left, right]: Vector2, [low, high]: Vector2, out: number): void {
  for (const side of SIDES) for (const y of [low + 0.12, high - 0.12]) stud(thing, [(left + right) / 2, y, side * out], side, 0.018);
}

/** The head of a nail that looks to that side. */
function stud(thing: Thing, [x, y, z]: Vector3, side: number, radius: number): void {
  const outline: Vector2[] = [
    [radius, -0.002],
    [radius * 0.8, radius * 0.3],
    [radius * 0.4, radius * 0.5],
    [0, radius * 0.55],
  ];
  thing.turned(outline, lying([x, y, z], [0, 1, 0], [0, 0, side]), BLACK_IRON, { around: 10 });
}

function hinges(thing: Thing, [wide, high, thick]: Size): void {
  for (const share of [0.12, 0.5, 0.88]) {
    const [x, y, z] = [-wide / 2 + 0.004, share * high, thick / 2];
    thing.rod(
      [
        [x, y - 0.05, z],
        [x, y + 0.05, z],
      ],
      0.008,
      BLACK_IRON,
    );
  }
}

/** A plate with a knob and a hole for the key, on both sides. */
function knob(thing: Thing, [x, y]: Vector2, thick: number): void {
  const outline: Vector2[] = [
    [0.02, 0],
    [0.012, 0.008],
    [0.009, 0.026],
    [0.02, 0.034],
    [0.027, 0.045],
    [0.024, 0.056],
    [0, 0.062],
  ];
  for (const side of SIDES) {
    const out: Vector3 = [0, 0, side];
    thing.board({ wide: 0.045, thick: 0.004, long: 0.2 }, lying([x, y, side * (thick / 2 + 0.001)], out, [0, 1, 0]), BRASS, {
      dye: 0.6,
      bevel: 0.0015,
    });
    thing.turned(outline, lying([x, y + 0.03, side * thick * 0.5], [0, 1, 0], out), BRASS, { around: 18 });
    thing.rod(
      [
        [x, y - 0.045, side * (thick / 2 + 0.002)],
        [x, y - 0.06, side * (thick / 2 + 0.002)],
      ],
      0.004,
      BLACK_IRON,
    );
  }
}

function ringHandle(thing: Thing, [x, y]: Vector2, thick: number): void {
  for (const side of SIDES) {
    const z = side * thick * 0.4;
    stud(thing, [x, y, z], side, 0.024);
    const ring = Array.from({ length: 17 }, (_, step): Vector3 => {
      const angle = ((step % 16) / 16) * 2 * Math.PI;
      return [x + 0.036 * Math.sin(angle), y - 0.034 + 0.036 * Math.cos(angle), z + side * 0.014];
    });
    thing.rod(ring, 0.005, BLACK_IRON);
  }
}

function lever(thing: Thing, [x, y, z]: Vector3, side: number): void {
  thing.rod(
    [
      [x, y, z],
      [x, y, z + side * 0.03],
    ],
    0.016,
    BLACK_IRON,
    12,
  );
  thing.rod(
    [
      [x + 0.03, y + 0.01, z + side * 0.03],
      [x, y, z + side * 0.032],
      [x - 0.16, y - 0.04, z + side * 0.034],
    ],
    0.01,
    BLACK_IRON,
  );
}

/** Splashed from the ground, which rots the lower end. */
function dirty(thing: Thing): Thing {
  thing.darken(([, y]) => 1 - 0.5 * Math.max(0, 1 - y / 0.4));
  return thing;
}

/** What is painted, with a large panel in the middle. */
export const PAINTED: Row[] = [
  { from: 0.05, to: 0.22, columns: 1, filling: "planks" },
  { from: 0.27, to: 0.74, columns: 1 },
  { from: 0.8, to: 0.94, columns: 1 },
];
export const TWO_BY_TWO: Row[] = [
  { from: 0.07, to: 0.46, columns: 2 },
  { from: 0.54, to: 0.95, columns: 2 },
];
export const TWO: Row[] = [
  { from: 0.06, to: 0.47, columns: 1 },
  { from: 0.52, to: 0.96, columns: 1 },
];
export const GLAZED: Row[] = [
  { from: 0.06, to: 0.5, columns: 1, filling: "planks" },
  { from: 0.58, to: 0.94, columns: 1, filling: "glass" },
];
