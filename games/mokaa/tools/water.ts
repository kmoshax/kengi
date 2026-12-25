// Finds the water of a level. There it is a part without a solid inside, and what is painted on top of it says what kind of water it is.
import type { Vector3 } from "../../../engine/scene/authoring/vectors.ts";
import type { Bsp, Brush } from "./bsp.ts";
import { waterName } from "./materials.ts";

/** Full of water up to its top. */
export interface Water {
  low: Vector3;
  high: Vector3;
  name: string;
}

const WATER = 0x20;

/** Metres between what still counts as the same height or side. */
const NEAR = 0.03;

/** `toMetres` also turns a place from there to here. */
export function watersOf(level: Bsp, toMetres: (place: Vector3) => Vector3): Water[] {
  const tops = paintedTops(level, toMetres);
  const boxes = level.brushes.filter(brush => level.shaders[brush.shader]!.contents & WATER).map(brush => boxOf(level, brush, toMetres));
  return joined(boxes.map(box => ({ ...box, name: nameOf(box, tops) })));
}

/** The corners of all painted water. */
function paintedTops(level: Bsp, toMetres: (place: Vector3) => Vector3): { place: Vector3; name: string }[] {
  return level.surfaces.flatMap(({ shader, firstVertex, vertices }) => {
    const name = waterName(level.shaders[shader]!.name);
    if (!name) return [];
    return level.vertices.slice(firstVertex, firstVertex + vertices).map(({ position }) => ({ place: toMetres(position), name }));
  });
}

/** The painted corner that is nearest to its top knows best. */
function nameOf({ low, high }: Omit<Water, "name">, tops: { place: Vector3; name: string }[]): string {
  const away = (place: Vector3) =>
    Math.hypot(
      Math.max(low[0] - place[0], 0, place[0] - high[0]),
      place[1] - high[1],
      Math.max(low[2] - place[2], 0, place[2] - high[2]),
    );
  let nearest = { far: Infinity, name: "water" };
  for (const { place, name } of tops) {
    const far = away(place);
    if (far < nearest.far) nearest = { far, name };
  }
  return nearest.name;
}

/** Slanted sides are not kept: what is outside of them is inside of a wall. */
function boxOf(level: Bsp, brush: Brush, toMetres: (place: Vector3) => Vector3): Omit<Water, "name"> {
  const least: Vector3 = [-Infinity, -Infinity, -Infinity];
  const most: Vector3 = [Infinity, Infinity, Infinity];
  for (const side of level.sides.slice(brush.firstSide, brush.firstSide + brush.sides)) {
    const { normal, far } = level.planes[side.plane]!;
    normal.forEach((value, axis) => {
      if (value > 0.9999) most[axis] = Math.min(most[axis]!, far);
      if (value < -0.9999) least[axis] = Math.max(least[axis]!, -far);
    });
  }
  if (![...least, ...most].every(Number.isFinite)) throw new Error("some water has no end");

  const [first, second] = [toMetres(least), toMetres(most)];
  const pick = (choose: (a: number, b: number) => number) => first.map((value, axis) => choose(value, second[axis]!)) as Vector3;
  return { low: pick(Math.min), high: pick(Math.max) };
}

/** Two that lie side by side and are together a box again become one, so that no seam shows between them. */
function joined(waters: Water[]): Water[] {
  for (const [i, one] of waters.entries()) {
    for (const [j, other] of waters.entries()) {
      if (i >= j || !isOneBox(one, other)) continue;
      const rest = waters.filter(water => water !== one && water !== other);
      return joined([...rest, { ...one, low: smaller(one.low, other.low), high: larger(one.high, other.high) }]);
    }
  }
  return waters;
}

function isOneBox(one: Water, other: Water): boolean {
  const same = (axis: number) => isNear(one.low[axis]!, other.low[axis]!) && isNear(one.high[axis]!, other.high[axis]!);
  const meets = (axis: number) => one.low[axis]! <= other.high[axis]! + NEAR && other.low[axis]! <= one.high[axis]! + NEAR;
  return one.name === other.name && isNear(one.high[1], other.high[1]) && ((same(0) && meets(2)) || (same(2) && meets(0)));
}

function isNear(a: number, b: number): boolean {
  return Math.abs(a - b) < NEAR;
}

function smaller(a: Vector3, b: Vector3): Vector3 {
  return a.map((value, axis) => Math.min(value, b[axis]!)) as Vector3;
}

function larger(a: Vector3, b: Vector3): Vector3 {
  return a.map((value, axis) => Math.max(value, b[axis]!)) as Vector3;
}
