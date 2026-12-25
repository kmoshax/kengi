// Grass that stands high where nobody walks: on the lawns of a level, along its hedges and woods.
import type { Vector3 } from "../../../engine/scene/authoring/vectors.ts";
import { unevenAt } from "./leafy-walls.ts";

/** In metres, with the height in the middle, like everything here. */
export type Triangle = [Vector3, Vector3, Vector3];

interface Tuft {
  foot: Vector3;
  yaw: number;
  high: number;
}

/** From one tuft to the next. */
const APART = 0.55;
/** So far from a hedge the last ones stand, and the nearer the more there are. */
const REACH = 1.4;

export function tuftsBeside(hedges: Vector3[], lawns: Triangle[]): Tuft[] {
  const near = Map.groupBy(hedges, ([x, , z]) => cellOf(x, z));
  return lawns.flatMap(lawn =>
    placesIn(lawn).flatMap(([x, z]) => {
      const [chance, turn, size] = unevenAt([x * 1000, z * 1000, 0]);
      const far = distanceTo(near, x, z);
      const height = heightOn(lawn, x, z);
      if (far > REACH * Math.sqrt(chance) || height === undefined) return [];
      return [{ foot: [x, height - 0.01, z], yaw: turn * 7, high: (0.45 - 0.15 * far) * (0.6 + 0.6 * size) }];
    }),
  );
}

/** Places on an uneven grid, so that lawns beside each other share it. */
function placesIn(lawn: Triangle): [number, number][] {
  const [left, right] = rangeOf(lawn.map(([x]) => x));
  const [front, back] = rangeOf(lawn.map(([, , z]) => z));
  const places: [number, number][] = [];
  for (let column = left; column <= right; column++) {
    for (let row = front; row <= back; row++) {
      const [aside, ahead] = unevenAt([column, row, 0]);
      places.push([(column + aside) * APART, (row + ahead) * APART]);
    }
  }
  return places;
}

function rangeOf(places: number[]): [number, number] {
  return [Math.floor(Math.min(...places) / APART) - 1, Math.ceil(Math.max(...places) / APART)];
}

function cellOf(x: number, z: number): string {
  return `${Math.floor(x / REACH)} ${Math.floor(z / REACH)}`;
}

function distanceTo(near: Map<string, Vector3[]>, x: number, z: number): number {
  const steps = [-REACH, 0, REACH];
  const around = steps.flatMap(aside => steps.flatMap(ahead => near.get(cellOf(x + aside, z + ahead)) ?? []));
  return Math.min(...around.map(([hedgeX, , hedgeZ]) => Math.hypot(hedgeX - x, hedgeZ - z)));
}

/** Nothing when the place is not on the triangle. */
function heightOn([a, b, c]: Triangle, x: number, z: number): number | undefined {
  const area = (b[0] - a[0]) * (c[2] - a[2]) - (c[0] - a[0]) * (b[2] - a[2]);
  const second = ((x - a[0]) * (c[2] - a[2]) - (c[0] - a[0]) * (z - a[2])) / area;
  const third = ((b[0] - a[0]) * (z - a[2]) - (x - a[0]) * (b[2] - a[2])) / area;
  const isInside = Number.isFinite(second) && second >= 0 && third >= 0 && second + third <= 1;
  return isInside ? a[1] + second * (b[1] - a[1]) + third * (c[1] - a[1]) : undefined;
}
