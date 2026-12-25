// Sews a head onto a body. Both come from somewhere else and have a neck of their own: both are cut by a plane, the skin of the body is
// pulled onto the skin of the head around it, and a thin ring joins them. From then on nobody can tell that there were two.
import { add, cross, dot, length, scale, subtract, unit, type Vector2, type Vector3 } from "../../scene/authoring/vectors.ts";
import { Rays } from "./rays.ts";
import { smooth } from "./regions.ts";
import { type Corner } from "./shapes.ts";
import { type Joints } from "./skeleton.ts";

/** How much each bone holds a point. */
export type Holds = Record<string, number>;

/** A body that has a head of its own. Everything is in metres, and the feet are on the ground. */
export interface Naked {
  points: Float32Array;
  places: Float32Array;
  polygons: Corner[][];
  joints: Joints;
  holds: Holds[];
  eyes: { left: Vector3; right: Vector3 };
}

export interface Sewn {
  points: Float32Array;
  places: Float32Array;
  /** What is left of the head's polygons, under the same numbers. */
  head: Corner[][];
  body: Corner[][];
  /** How the points move for each face. */
  faces: Float32Array[];
  /** Nothing for points that the head alone decides about. */
  holds: (Holds | undefined)[];
}

/** The same body, so far above the ground. */
export function raised(naked: Naked, by: number): Naked {
  const up = (at: Vector3): Vector3 => add(at, [0, by, 0]);
  return {
    ...naked,
    points: naked.points.map((value, i) => (i % 3 === 1 ? value + by : value)),
    joints: new Map([...naked.joints].map(([name, at]) => [name, up(at)])),
    eyes: { left: up(naked.eyes.left), right: up(naked.eyes.right) },
  };
}

/** The neck is cut so far above its joint, and lower in front. */
const seam_height = 0.025;
const seam_up = unit([0, 1, 0.35]);
/** The ring is so high. */
const ring = 0.004;
/** Skin of the body goes over into the neck of the head within so much, and faces begin to show within so much. */
const pull = 0.07;
const fade = 0.05;

/** `skin` are the numbers of those polygons of the head that are its outside. */
export function sewn(head: Omit<Sewn, "body" | "holds">, skin: (polygon: number) => boolean, naked: Naked): Sewn {
  const neck = add(naked.joints.get("neck")!, [0, seam_height, 0]);
  const above = (at: Vector3) => dot(subtract(at, neck), seam_up);

  const pulled = onto(head, skin, naked, neck, above);
  const upper = cut(head.points, head.places, head.head, (at, polygon) => (skin(polygon) ? above(at) - ring / 2 : 1));
  const lower = cut(pulled, naked.places, naked.polygons, at => -above(at) - ring / 2);

  const firstPoint = upper.points.length / 3;
  const firstPlace = upper.places.length / 2;
  const moved = ([point, place]: Corner): Corner => [point + firstPoint, place + firstPlace];
  const points = joined(upper.points, lower.points);
  const strip = ringBetween(points, upper.edge, lower.edge.map(moved), neck);

  const at = (point: number) => [...points.subarray(point * 3, point * 3 + 3)] as Vector3;
  /** The neck does not move where it is sewn. */
  const held = (moves: Float32Array) => {
    const out = joined(upper.followed(moves), new Float32Array(lower.points.length));
    for (let point = 0; point < firstPoint; point++) {
      const share = smooth(0, fade, above(at(point)) - ring / 2);
      for (let k = 0; k < 3; k++) out[point * 3 + k]! *= share;
    }
    return out;
  };

  const bodyHolds = lower.holds(naked.holds);
  return {
    points,
    places: joined(upper.places, lower.places),
    head: upper.polygons,
    body: [...lower.polygons.map(polygon => polygon.map(moved)), ...strip],
    faces: head.faces.map(held),
    holds: [...holdsOfNeck(upper, bodyHolds, lower.points, above, skinPoints(head.head, skin)), ...bodyHolds],
  };
}

/** Brings the skin of the body near the cut onto the skin of the head, along lines out of the middle of the neck. */
function onto(
  head: { points: Float32Array; head: Corner[][] },
  skin: (polygon: number) => boolean,
  naked: Naked,
  neck: Vector3,
  above: (at: Vector3) => number,
) {
  const outside = new Rays(head.points, trianglesOf(head.head.filter((_, i) => skin(i))));
  const up = unit(subtract(naked.joints.get("head")!, naked.joints.get("neck")!));
  const out = naked.points.slice();
  for (let i = 0; i < out.length; i += 3) {
    const at = [...out.subarray(i, i + 3)] as Vector3;
    const middle = add(neck, scale(up, dot(subtract(at, neck), up)));
    const way = subtract(at, middle);
    // The shoulders stay as they are.
    const share = smooth(pull, 0.01, Math.abs(above(at))) * smooth(0.12, 0.075, length(way));
    if (share === 0) continue;
    const reach = 0.25;
    const hit = outside.hit(add(middle, scale(unit(way), reach)), scale(unit(way), -1), reach);
    if (!hit) continue;
    const goal = add(middle, scale(unit(way), reach - hit.far));
    out.set(add(at, scale(subtract(goal, at), share)), i);
  }
  return out;
}

/** Close to the cut the neck of the head is held like the body below it. */
function holdsOfNeck(
  upper: Cut,
  body: Holds[],
  bodyPoints: Float32Array,
  above: (at: Vector3) => number,
  skin: Set<number>,
): (Holds | undefined)[] {
  const edge = body.flatMap((holds, i) => {
    const at = [...bodyPoints.subarray(i * 3, i * 3 + 3)] as Vector3;
    return Math.abs(above(at)) < 0.02 ? [{ at, holds }] : [];
  });
  return Array.from({ length: upper.points.length / 3 }, (_, i) => {
    const at = [...upper.points.subarray(i * 3, i * 3 + 3)] as Vector3;
    if (above(at) > fade || !(skin.has(i) || i >= upper.known)) return undefined;
    return edge.reduce((best, other) => (length(subtract(other.at, at)) < length(subtract(best.at, at)) ? other : best)).holds;
  });
}

function skinPoints(polygons: Corner[][], skin: (polygon: number) => boolean): Set<number> {
  return new Set(polygons.filter((_, i) => skin(i)).flatMap(polygon => polygon.map(([point]) => point)));
}

/** Part of a mesh, with new points where the edges cross the cut. */
interface Cut {
  points: Float32Array;
  places: Float32Array;
  polygons: Corner[][];
  /** The new points, in the order around the neck. */
  edge: Corner[];
  /** So many points were there before. */
  known: number;
  followed(moves: Float32Array): Float32Array;
  holds(holds: Holds[]): Holds[];
}

/** Keeps what is above zero (after Sutherland and Hodgman, 1974). */
function cut(points: Float32Array, places: Float32Array, polygons: Corner[][], heightOf: (at: Vector3, polygon: number) => number): Cut {
  const known = points.length / 3;
  const mixes: { a: number; b: number; share: number }[] = [];
  const placeMixes: typeof mixes = [];
  const made = new Map<string, number>();
  const mixed = (list: typeof mixes, first: number, kind: string, a: number, b: number, share: number) => {
    const name = a < b ? `${kind}${a},${b}` : `${kind}${b},${a}`;
    if (!made.has(name)) made.set(name, first + list.push({ a, b, share }) - 1);
    return made.get(name)!;
  };
  const next = new Map<number, Corner[]>();

  const left = polygons.map((polygon, number) => {
    const heights = polygon.map(([point]) => heightOf([...points.subarray(point * 3, point * 3 + 3)] as Vector3, number));
    if (heights.every(height => height >= 0)) return polygon;
    const crossings: Corner[] = [];
    const out = polygon.flatMap((corner, i) => {
      const j = (i + 1) % polygon.length;
      const here = heights[i]! >= 0;
      if (here === heights[j]! >= 0) return here ? [corner] : [];
      const share = heights[i]! / (heights[i]! - heights[j]!);
      const [other, otherPlace] = polygon[j]!;
      const crossing: Corner = [
        mixed(mixes, known, "p", corner[0], other, share),
        mixed(placeMixes, places.length / 2, "t", corner[1], otherPlace, share),
      ];
      crossings.push(crossing);
      return here ? [corner, crossing] : [crossing];
    });
    if (crossings.length === 2)
      for (const [one, two] of [crossings, crossings.toReversed()]) next.set(one![0], [...(next.get(one![0]) ?? []), two!]);
    return out;
  });

  const followed = (list: Float32Array, width: number, by: typeof mixes) => {
    const added = by.flatMap(({ a, b, share }) =>
      Array.from({ length: width }, (_, k) => list[a * width + k]! * (1 - share) + list[b * width + k]! * share),
    );
    return joined(list, new Float32Array(added));
  };
  return {
    points: followed(points, 3, mixes),
    places: followed(places, 2, placeMixes),
    polygons: left,
    edge: longestLoop(next),
    known,
    followed: moves => followed(moves, 3, mixes),
    holds: holds => [
      ...holds,
      ...mixes.map(({ a, b, share }) => {
        const out: Holds = {};
        for (const [name, value] of Object.entries(holds[a]!)) out[name] = value * (1 - share);
        for (const [name, value] of Object.entries(holds[b]!)) out[name] = (out[name] ?? 0) + value * share;
        return out;
      }),
    ],
  };
}

/** Whatever is inside of a throat makes shorter ones. */
function longestLoop(next: Map<number, Corner[]>): Corner[] {
  const left = new Set(next.keys());
  let longest: Corner[] = [];
  for (const begin of next.keys()) {
    if (!left.has(begin)) continue;
    const loop: Corner[] = [];
    let here = begin;
    while (true) {
      left.delete(here);
      const ahead = next.get(here)!.find(([point]) => left.has(point));
      if (!ahead) break;
      loop.push(ahead);
      here = ahead[0];
    }
    const last = next.get(here)!.find(([point]) => point === begin);
    if (last) loop.push(last);
    if (loop.length > longest.length) longest = loop;
  }
  return longest;
}

/** Triangles between two lines around the neck. */
function ringBetween(points: Float32Array, upper: Corner[], lower: Corner[], neck: Vector3): Corner[][] {
  const side = unit(cross(seam_up, [0, 0, 1]));
  const ahead = cross(side, seam_up);
  const angle = ([point]: Corner) => {
    const way = subtract([...points.subarray(point * 3, point * 3 + 3)] as Vector3, neck);
    return Math.atan2(dot(way, side), dot(way, ahead));
  };
  const around = (loop: Corner[]) => loop.map(corner => ({ corner, angle: angle(corner) })).sort((a, b) => a.angle - b.angle);
  const above = around(upper);
  const below = around(lower);
  const at = (loop: typeof above, i: number) => ({
    ...loop[i % loop.length]!,
    angle: loop[i % loop.length]!.angle + (i >= loop.length ? 2 * Math.PI : 0),
  });

  const out: Corner[][] = [];
  let i = 0;
  let j = 0;
  while (i < above.length || j < below.length) {
    const a = at(above, i);
    const b = at(below, j);
    // The ring is thin, and has the picture of the skin above it.
    const underneath: Corner = [b.corner[0], a.corner[1]];
    const goesAbove = j >= below.length || (i < above.length && at(above, i + 1).angle < at(below, j + 1).angle);
    out.push(
      goesAbove ? [a.corner, underneath, at(above, i + 1).corner] : [a.corner, underneath, [at(below, j + 1).corner[0], a.corner[1]]],
    );
    if (goesAbove) i += 1;
    else j += 1;
  }
  return out;
}

function trianglesOf(polygons: Corner[][]): Uint32Array {
  return Uint32Array.from(
    polygons.flatMap(polygon => polygon.slice(2).flatMap((_, i) => [polygon[0]![0], polygon[i + 1]![0], polygon[i + 2]![0]])),
  );
}

function joined(a: Float32Array, b: Float32Array): Float32Array {
  const out = new Float32Array(a.length + b.length);
  out.set(a);
  out.set(b, a.length);
  return out;
}
