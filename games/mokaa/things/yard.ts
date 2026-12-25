// What stands around outside: tank traps, pews, spools and boxes.
import type { Look } from "../../../engine/scene/authoring/shapes.ts";
import { lying, Thing } from "../../../engine/scene/authoring/thing.ts";
import { cross, unit, type Vector2, type Vector3 } from "../../../engine/scene/authoring/vectors.ts";
import { BLACK_IRON } from "./looks.ts";

/** Three beams of rolled steel that cross each other, held by plates and bolts, as armies put them onto beaches. */
export function hedgehog(look: Look, seed: number): Thing {
  const thing = new Thing(seed);
  const middle: Vector3 = [0, 0.93, 0.07];
  const tall = 0.57;
  const flat = Math.sqrt(1 - tall * tall);
  for (const third of [0, 1, 2]) {
    const angle = Math.PI / 2 + (third / 3) * 2 * Math.PI;
    const along: Vector3 = [flat * Math.cos(angle), tall, flat * Math.sin(angle)];
    const beside = unit(cross(along, [0, 1, 0]));
    const at = middle.map((value, axis) => value + beside[axis]! * 0.075) as Vector3;
    beam(thing, at, along, beside, 3.18 / 2, look);
  }
  for (const side of [-1, 1]) {
    const up = unit([side, 0.4, 0.5]);
    const place = lying(middle.map((value, axis) => value + up[axis]! * 0.12) as Vector3, up, unit(cross(up, [0, 1, 0])));
    thing.board({ wide: 0.34, thick: 0.014, long: 0.34 }, place, look, { dye: 0.7 });
  }
  thing.darken(([, y]) => 1 - 0.4 * Math.max(0, 1 - y / 0.3));
  return thing;
}

/** A web between two flanges. `half` is half of its length. */
function beam(thing: Thing, at: Vector3, along: Vector3, beside: Vector3, half: number, look: Look): void {
  const [high, wide, thick] = [0.15, 0.13, 0.013];
  const dye = thing.between(0.75, 1);
  const up = cross(beside, along);
  thing.board({ wide: thick, thick: high, long: 2 * half }, lying(at, up, along), look, { dye, bevel: 0.002 });
  for (const side of [-1, 1]) {
    const place = at.map((value, axis) => value + up[axis]! * side * (high / 2)) as Vector3;
    thing.board({ wide, thick, long: 2 * half }, lying(place, up, along), look, { dye, bevel: 0.003 });
  }
}

/** A bench for a church, with its back behind. */
export function pew([wide, high, deep]: Vector3, look: Look, seed: number): Thing {
  const thing = new Thing(seed);
  const [half, front, back, seat] = [wide / 2, -deep / 2, deep / 2, 0.5];
  const between = 2 * half - 0.09;
  for (const side of [-1, 1]) {
    const x = side * (half - 0.024);
    const out: Vector3 = [side, 0, 0];
    thing.board({ wide: deep - 0.06, thick: 0.048, long: 0.68 }, lying([x, 0.34, -0.03], out, [0, 1, 0]), look, { bevel: 0.01, dye: 0.8 });
    const lean = unit([0, high - 0.6, 0.12]);
    thing.board({ wide: 0.2, thick: 0.048, long: high - 0.55 }, lying([x, (high + 0.55) / 2, back - 0.16], out, lean), look, {
      bevel: 0.01,
      dye: 0.8,
    });
    thing.turned(
      [
        [0.11, -0.027],
        [0.115, 0],
        [0.11, 0.027],
        [0, 0.03],
      ],
      lying([x, high - 0.1, back - 0.11], [0, 1, 0], out),
      look,
      { around: 24, dye: 0.85 },
    );
  }

  const plank = (at: Vector3, up: Vector3, broad: number, dye: number) =>
    thing.board({ wide: broad, thick: 0.03, long: between }, lying(at, up, [1, 0, 0]), look, { bevel: 0.006, dye });
  plank([0, seat, front + 0.2], [0, 1, 0.06], 0.4, 0.86);
  const leaning = unit([0, 0.14, -1]);
  for (const [i, y] of [0.72, 0.91, 1.1].entries()) plank([0, y, back - 0.21 + i * 0.027], leaning, 0.186, thing.between(0.75, 0.88));
  plank([0, high - 0.1, back - 0.11], [0, 1, 0], 0.09, 0.85);
  plank([0, 0.3, back - 0.24], [0, 0, 1], 0.3, 0.6);
  return thing;
}

/** Two discs of planks with cable wound between them. It lies on one of them. */
export function spool(wood: Look, cable: Look, seed: number): Thing {
  const thing = new Thing(seed);
  const [far, high, thick] = [0.6, 0.91, 0.075];
  const [round, flat] = [far - 0.006, { around: 36, dye: 0.75 }];
  for (const low of [0, high - thick]) {
    const outline: Vector2[] = [
      [round, 0],
      [far, 0.006],
      [far, thick - 0.006],
      [round, thick],
    ];
    thing.turned(outline, lying([0, low, 0], [0, 0, 1], [0, 1, 0]), wood, flat);
    thing.disc(round, lying([0, low + thick, 0], [0, 0, 1], [0, 1, 0]), wood, flat);
  }
  thing.disc(round, lying([0, high - thick, 0], [0, 0, 1], [0, -1, 0]), wood, flat);

  const turns = 17;
  const each = (high - 2 * thick) / turns;
  const wound = Array.from({ length: turns }, (_, i): Vector2[] =>
    [-0.5, -0.3, 0, 0.3, 0.5].map(at => [0.49 + Math.sqrt(Math.max(0, 0.25 - at * at)) * each, thick + (i + 0.5 + at) * each]),
  ).flat();
  thing.turned(wound, lying([0, 0, 0], [0, 0, 1], [0, 1, 0]), cable, { around: 32 });
  for (let i = 0; i < 8; i++) {
    const angle = (i / 8) * 2 * Math.PI;
    const at: Vector3 = [0.36 * Math.cos(angle), high, 0.36 * Math.sin(angle)];
    thing.turned(
      [
        [0.018, 0],
        [0.014, 0.008],
        [0, 0.01],
      ] as Vector2[],
      lying(at, [0, 0, 1], [0, 1, 0]),
      BLACK_IRON,
      { around: 6 },
    );
  }
  return thing;
}

/** For fuses, on a wall behind it. Its zero is at its lower end. */
export function fuseBox(look: Look, seed: number): Thing {
  const thing = new Thing(seed);
  const board = (low: Vector3, high: Vector3, dye: number, bevel: number) => {
    const middle = low.map((value, axis) => (value + high[axis]!) / 2) as Vector3;
    const [wide, long, thick] = high.map((value, axis) => value - low[axis]!) as Vector3;
    thing.board({ wide, long, thick }, lying(middle, [0, 0, -1], [0, 1, 0]), look, { dye, bevel });
  };
  board([-0.17, 0.02, -0.105], [0.17, 0.47, -0.02], 0.7, 0.004);
  board([-0.175, 0.012, -0.12], [0.175, 0.478, -0.107], 0.85, 0.004);
  board([-0.13, 0.06, -0.134], [0.13, 0.43, -0.118], 0.9, 0.008);
  thing.rod(
    [
      [0.15, 0.25, -0.12],
      [0.15, 0.25, -0.14],
      [0.15, 0.2, -0.143],
    ] as Vector3[],
    0.006,
    BLACK_IRON,
  );
  for (const y of [0.1, 0.38])
    thing.rod(
      [
        [-0.178, y, -0.112],
        [-0.178, y + 0.06, -0.112],
      ] as Vector3[],
      0.007,
      BLACK_IRON,
    );
  for (const x of [-0.09, 0.02])
    thing.rod(
      [
        [x, 0.47, -0.06],
        [x, 0.485, -0.06],
      ] as Vector3[],
      0.022,
      BLACK_IRON,
      14,
    );
  return thing;
}
