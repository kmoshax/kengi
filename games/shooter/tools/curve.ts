// Turns a curved surface into flat triangles. It is a net of points, and every three by three of them bend one smooth piece.
import { unit, type Vector2, type Vector3 } from "../../../engine/scene/authoring/vectors.ts";

export interface Point {
  position: Vector3;
  normal: Vector3;
  uv: Vector2;
}

/** Into how many strips each smooth piece is cut, in both directions. */
const STRIPS = 8;

/** `net` has its points row by row, `wide` in each row. */
export function flatten(net: Point[], wide: number): { points: Point[]; indices: number[] } {
  const deep = net.length / wide;
  const across = ((wide - 1) / 2) * STRIPS + 1;
  const down = ((deep - 1) / 2) * STRIPS + 1;

  const points = Array.from({ length: across * down }, (_, i) => pointAt(net, wide, (i % across) / STRIPS, Math.floor(i / across) / STRIPS));
  const indices = Array.from({ length: (across - 1) * (down - 1) }, (_, i) => {
    const corner = i + Math.floor(i / (across - 1));
    return [corner, corner + across, corner + 1, corner + 1, corner + across, corner + across + 1];
  });

  return { points, indices: indices.flat() };
}

/** `x` and `y` count smooth pieces. */
function pointAt(net: Point[], wide: number, x: number, y: number): Point {
  const deep = net.length / wide;
  const column = Math.min(Math.floor(x), (wide - 3) / 2);
  const row = Math.min(Math.floor(y), (deep - 3) / 2);
  const shares = sharesAt(y - row).flatMap(down => sharesAt(x - column).map(across => down * across));
  const nine = shares.map((_, i) => net[(row * 2 + Math.floor(i / 3)) * wide + column * 2 + (i % 3)]!);

  const mixed = <Numbers extends number[]>(of: (point: Point) => Numbers) =>
    of(nine[0]!).map((_, axis) => nine.reduce((sum, point, i) => sum + of(point)[axis]! * shares[i]!, 0)) as Numbers;

  return { position: mixed(point => point.position), normal: unit(mixed(point => point.normal)), uv: mixed(point => point.uv) };
}

/** How much the first, the middle and the last of three points count. */
function sharesAt(along: number): Vector3 {
  const rest = 1 - along;
  return [rest * rest, 2 * rest * along, along * along];
}
