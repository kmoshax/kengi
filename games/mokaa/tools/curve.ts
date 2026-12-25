// Turns a curved surface into flat cells. It is a net of points, and every three by three of them bend one smooth piece.
import { add, length, scale, subtract, unit, type Vector3 } from "../../../engine/scene/authoring/vectors.ts";
import type { Cell, Net, Point } from "./cells.ts";

/** So far may a flat cell lie beside the true curve, in units of the level. */
const TOLERANCE = 0.4;
const MOST_STRIPS = 12;

/** `points` go row by row, `wide` in each row. */
export function flatten(points: Point[], wide: number): Net {
  const deep = points.length / wide;
  const rows = Array.from({ length: deep }, (_, y) => points.slice(y * wide, (y + 1) * wide));
  const columns = Array.from({ length: wide }, (_, x) => rows.map(row => row[x]!));

  const stripsAcross = stripsFor(rows);
  const stripsDown = stripsFor(columns);
  const across = ((wide - 1) / 2) * stripsAcross + 1;
  const down = ((deep - 1) / 2) * stripsDown + 1;

  return {
    points: Array.from({ length: across * down }, (_, i) =>
      pointAt(rows, (i % across) / stripsAcross, Math.floor(i / across) / stripsDown),
    ),
    cells: Array.from({ length: (across - 1) * (down - 1) }, (_, i): Cell => {
      const first = i + Math.floor(i / (across - 1));
      return [first, first + across, first + across + 1, first + 1];
    }),
  };
}

/** Into how many strips each smooth piece has to be cut along these lines. What is straight needs only one. */
function stripsFor(lines: Point[][]): number {
  const bends = lines.flatMap(line =>
    line.slice(2).map((last, i) => (i % 2 === 0 ? bendOf(line[i]!.position, line[i + 1]!.position, last.position) : 0)),
  );
  return Math.min(Math.max(Math.ceil(Math.sqrt(Math.max(...bends) / TOLERANCE)), 1), MOST_STRIPS);
}

/** How far the curve that three points bend goes away from a straight line. */
function bendOf(first: Vector3, middle: Vector3, last: Vector3): number {
  return length(subtract(add(first, last), scale(middle, 2))) / 4;
}

/** `x` and `y` count smooth pieces. */
function pointAt(rows: Point[][], x: number, y: number): Point {
  const column = Math.min(Math.floor(x), (rows[0]!.length - 3) / 2);
  const row = Math.min(Math.floor(y), (rows.length - 3) / 2);
  const nine = rows.slice(row * 2, row * 2 + 3).flatMap(line => line.slice(column * 2, column * 2 + 3));
  const shares = sharesAt(y - row).flatMap(down => sharesAt(x - column).map(across => down * across));

  const mixed = <Numbers extends number[]>(of: (point: Point) => Numbers) =>
    of(nine[0]!).map((_, axis) => nine.reduce((sum, point, i) => sum + of(point)[axis]! * shares[i]!, 0)) as Numbers;

  return { position: mixed(point => point.position), normal: unit(mixed(point => point.normal)), uv: mixed(point => point.uv) };
}

/** How much the first, the middle and the last of three points count. */
function sharesAt(along: number): Vector3 {
  const rest = 1 - along;
  return [rest * rest, 2 * rest * along, along * along];
}
