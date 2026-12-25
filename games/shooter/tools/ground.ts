// Turns the pieces of open ground of a level into cells.
import { add, cross, subtract, unit, type Vector3 } from "../../../engine/scene/authoring/vectors.ts";
import type { Ground } from "./bsp.ts";
import { trianglesOf, type Cell, type Net } from "./cells.ts";

const POINTS = 9;
const APART = 64;

/** The line that cuts a cell in two changes its direction from each cell to the next. All of them look up. */
const CELLS = Array.from({ length: (POINTS - 1) ** 2 }, (_, i): Cell => {
  const [x, y] = [i % (POINTS - 1), Math.floor(i / (POINTS - 1))];
  const near = y * POINTS + x;
  const far = near + POINTS;
  return (x + y) % 2 === 0 ? [near, near + 1, far + 1, far] : [near + 1, far + 1, far, near];
});

export function netsOf(grounds: Ground[]): { shader: number; net: Net }[] {
  const pieces = grounds.map(ground => ({ shader: ground.shader, positions: positionsOf(ground) }));
  const normals = normalsOf(pieces.map(piece => piece.positions));

  return pieces.map(({ shader, positions }) => ({
    shader,
    net: { cells: CELLS, points: positions.map(position => ({ position, normal: normals.get(String(position))!, uv: [0, 0] })) },
  }));
}

function positionsOf({ corner, heights }: Ground): Vector3[] {
  return heights.map((height, i) => add(corner, [(i % POINTS) * APART, Math.floor(i / POINTS) * APART, height]));
}

/** Neighbours share the points between them, so light goes over from one to the next without an edge. */
function normalsOf(pieces: Vector3[][]): Map<string, Vector3> {
  const sums = new Map<string, Vector3>();
  const triangles = trianglesOf(CELLS);

  for (const positions of pieces) {
    for (let i = 0; i < triangles.length; i += 3) {
      const [a, b, c] = triangles.slice(i, i + 3).map(point => positions[point]!) as [Vector3, Vector3, Vector3];
      const facing = cross(subtract(b, a), subtract(c, a));
      for (const position of [a, b, c]) sums.set(String(position), add(sums.get(String(position)) ?? [0, 0, 0], facing));
    }
  }
  return new Map([...sums].map(([position, sum]) => [position, unit(sum)]));
}
