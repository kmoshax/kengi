// Reads heads that are given as OBJ files: one at rest, and one more for each shape that a face can take.
import { readFileSync } from "node:fs";

/** One corner of a polygon: the number of its point, and the number of its place on the pictures. */
export type Corner = [point: number, place: number];
export type Shape = { points: Float32Array; places: Float32Array; polygons: Corner[][] };

export function readShape(path: string): Shape {
  const { points, places, groups } = readGroups(path);
  return { points, places, polygons: [...groups.values()].flat() };
}

/** The polygons by the name of their group, which has to be in one piece. */
export function readGroups(path: string): Omit<Shape, "polygons"> & { groups: Map<string, Corner[][]> } {
  const points: number[] = [];
  const places: number[] = [];
  const groups = new Map<string, Corner[][]>();
  let polygons: Corner[][] = [];
  groups.set("", polygons);
  for (const line of linesOf(path)) {
    const [kind, ...words] = line.split(/\s+/);
    if (kind === "v") points.push(...words.slice(0, 3).map(Number));
    if (kind === "vt") places.push(...words.slice(0, 2).map(Number));
    if (kind === "g") {
      polygons = groups.get(words[0]!) ?? [];
      groups.set(words[0]!, polygons);
    }
    if (kind === "f") polygons.push(words.filter(Boolean).map(cornerOf));
  }
  return { points: new Float32Array(points), places: new Float32Array(places), groups };
}

/** How far each point is from where it rests. */
export function readMoves(path: string, rest: Float32Array): Float32Array {
  const moves = new Float32Array(rest.length);
  let next = 0;
  for (const line of linesOf(path)) {
    if (!line.startsWith("v ")) continue;
    for (const word of line.slice(2).trim().split(/\s+/).slice(0, 3)) {
      moves[next] = Number(word) - rest[next]!;
      next += 1;
    }
  }
  if (next !== rest.length) throw new Error(`${path} has ${next / 3} points instead of ${rest.length / 3}`);
  return moves;
}

function linesOf(path: string): string[] {
  return readFileSync(path, "utf8").split("\n");
}

/** They count from 1 in the file. */
function cornerOf(word: string): Corner {
  const [point, place] = word.split("/").map(Number);
  return [point! - 1, (place ?? 1) - 1];
}
