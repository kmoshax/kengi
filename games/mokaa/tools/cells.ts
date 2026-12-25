// Nets of points, which is what curved surfaces and open ground are made of.
import type { Vector2, Vector3 } from "../../../engine/scene/authoring/vectors.ts";

export interface Point {
  position: Vector3;
  normal: Vector3;
  uv: Vector2;
}

/** Four points of a net around one cell. It is cut in two from the first to the third. */
export type Cell = [number, number, number, number];

/** A net of points, and what lies between them. */
export interface Net {
  points: Point[];
  cells: Cell[];
}

export function trianglesOf(cells: Cell[]): number[] {
  return cells.flatMap(([a, b, c, d]) => [a, b, c, a, c, d]);
}
