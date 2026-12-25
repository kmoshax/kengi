// Single hairs that grow out of the skin. Each is bound to the skin at its root, so that it goes wherever the face takes it.
import { cross, dot, subtract, unit, type Vector2, type Vector3 } from "../../scene/authoring/vectors.ts";
import { type Bound } from "./person.ts";
import { type Rays } from "./rays.ts";
import { distance, middle, smooth, type Marks } from "./regions.ts";
import { type Corner } from "./shapes.ts";

export interface Strand {
  /** From the root to the tip. */
  points: Vector3[];
  /** Where each point of it goes along with the skin. */
  bound: Bound[];
  width: number;
  /** Tells it apart from its neighbours. */
  random: number;
  /** Lashes are darker than the hair of the head. */
  darkness: number;
}

const brows = [
  [21, 20, 19, 18, 17],
  [22, 23, 24, 25, 26],
];

export function grownBrows(marks: Marks, rest: Float32Array, triangles: Uint32Array, rays: Rays): Strand[] {
  const random = dice(7);
  return brows.flatMap(brow => {
    const line = brow.map(index => marks.at[index]!);
    return Array.from({ length: 420 }, () => {
      const along = random();
      const height = (random() + random() - 1) * 1;
      const thick = 0.0048 * smooth(-0.15, 0.2, along) * (1 - 0.62 * smooth(0.45, 1, along));
      const at = onLine(line, along);
      const outward = unit(subtract(onLine(line, Math.min(along + 0.05, 1.05)), onLine(line, along - 0.05)));
      const from: Vector3 = [at[0], at[1] + height * thick, at[2] + 0.03];
      const hit = rays.hit(from, [0, 0, -1], 0.08);
      if (!hit) return undefined;

      const corners = [...triangles.subarray(hit.triangle * 3, hit.triangle * 3 + 3)];
      const [a, b, c] = corners.map(point => [...rest.subarray(point * 3, point * 3 + 3)] as Vector3) as [Vector3, Vector3, Vector3];
      const normal = unit(cross(subtract(b, a), subtract(c, a)));
      const root: Vector3 = [from[0], from[1], from[2] - hit.far];
      const up = unit(subtract([0, 1, 0], scaled(normal, normal[1])));

      // At the nose they stand up, and further on they lie down along the brow, from both sides toward its middle.
      const lies = smooth(0, 0.4, along);
      const way = unit(sum(scaled(outward, 0.25 + lies), scaled(up, 1 - lies * 0.8 - height * 0.45 * lies + (random() - 0.5) * 0.3)));
      const long = (0.0055 + 0.0035 * random()) * (1 - 0.3 * smooth(0.7, 1, along));
      const points = [0, 0.33, 0.67, 1].map(part => {
        const lift = 0.0009 * Math.sin(part * Math.PI * 0.75) + 0.0001;
        return sum(root, sum(scaled(way, part * long), scaled(normal, lift - 2.2 * (part * long) ** 2)));
      });
      const bound = { points: corners, shares: [1 - hit.second - hit.third, hit.second, hit.third] };
      return { points, bound: points.map(() => bound), width: 0.00011, random: random(), darkness: 0.75 };
    }).filter(strand => strand !== undefined);
  });
}

/** Hair that was cut short lately. `isSeen` says where there is nothing over it. */
export function croppedHair(
  marks: Marks,
  rest: Float32Array,
  triangles: Uint32Array,
  isSeen: (at: Vector3, normal: Vector3) => boolean,
): Strand[] {
  const random = dice(5);
  const count = 5200;
  const at = (corner: number) => [...rest.subarray(corner * 3, corner * 3 + 3)] as Vector3;
  const grows = Array.from({ length: triangles.length / 3 }, (_, i) => [...triangles.subarray(i * 3, i * 3 + 3)])
    .map(corners => {
      const [a, b, c] = corners.map(at) as [Vector3, Vector3, Vector3];
      const across = cross(subtract(b, a), subtract(c, a));
      return { corners, normal: unit(across), size: Math.hypot(...across) };
    })
    .filter(({ corners, normal }) => {
      const place = middle(corners.map(at));
      return hairiness(place, marks) > 0 && isSeen(place, normal);
    });

  let area = 0;
  const areas = grows.map(({ size }) => (area += size));
  return Array.from({ length: grows.length > 0 ? count : 0 }, () => {
    const goal = random() * area;
    const { corners, normal } = grows[areas.findIndex(value => value >= goal)]!;
    const [first, second] = [Math.sqrt(random()), random()];
    const shares = [1 - first, first * (1 - second), first * second];
    const root = corners.reduce((total, corner, i) => sum(total, scaled(at(corner), shares[i]!)), [0, 0, 0] as Vector3);
    // Toward its edge it gets thinner.
    if (random() > hairiness(root, marks)) return undefined;

    const down: Vector3 = [(random() - 0.5) * 0.5, -1, -0.45 + (random() - 0.5) * 0.4];
    const way = unit(subtract(down, scaled(normal, dot(down, normal))));
    const long = 0.007 + 0.007 * random();
    const points = [0, 0.5, 1].map(part => sum(root, sum(scaled(way, part * long), scaled(normal, 0.0003 + 0.0022 * Math.sin(part * 2)))));
    const bound = { points: corners, shares };
    return { points, bound: points.map(() => bound), width: 0.00022, random: random(), darkness: 0.55 };
  }).filter(strand => strand !== undefined);
}

/** How thick hair grows somewhere on a head, from 0 to 1. */
export function hairiness(at: Vector3, marks: Marks): number {
  const ear = middle([marks.at[0]!, marks.at[16]!]);
  const [, up, ahead] = subtract(at, ear);
  const isOnEar = up > -0.035 && up < 0.04 && ahead > -0.034 && ahead < 0.006;
  if (isOnEar) return 0;
  // In front of the ear it begins at the temple, and behind it goes down to the nape.
  const temple = smooth(0.032, 0.02, ahead - 0.25 * smooth(0.03, 0.07, up) * 0.1) * smooth(-0.004, 0.014, up);
  const nape = smooth(-0.02, -0.036, ahead) * smooth(-0.062, -0.03, up);
  return Math.max(temple, nape);
}

/** Along strips that show where lashes go: across a strip is along the lid, and up a strip is from the root to the tip. */
export function grownLashes(polygons: Corner[][], places: Float32Array, rest: Float32Array, eyes: Vector3[]): Strand[] {
  const random = dice(11);
  const at = (point: number) => [...rest.subarray(point * 3, point * 3 + 3)] as Vector3;
  const place = (corner: Corner) => [...places.subarray(corner[1] * 2, corner[1] * 2 + 2)] as Vector2;

  return stripsOf(polygons).flatMap(strip => {
    const all = strip.flat();
    const low = [0, 1].map(k => Math.min(...all.map(corner => place(corner)[k]!)));
    const high = [0, 1].map(k => Math.max(...all.map(corner => place(corner)[k]!)));
    const toEye = (row: number) => {
      const points = all.filter(corner => Math.abs(place(corner)[1] - row) < 1e-4).map(([point]) => at(point));
      return Math.min(...eyes.map(eye => distance(eye, middle(points))));
    };
    const rootIsLow = toEye(low[1]!) < toEye(high[1]!);
    const isUpper = middle(all.map(([point]) => at(point)))[1] > Math.min(...eyes.map(eye => eye[1]));

    return Array.from({ length: isUpper ? 46 : 30 }, () => {
      const across = low[0]! + (high[0]! - low[0]!) * (0.01 + 0.98 * random());
      const long = 0.65 + 0.35 * random();
      const lean = (random() - 0.5) * 0.03;
      const bound = [0, 0.25, 0.5, 0.75, 1].flatMap(part => {
        const up = rootIsLow ? part * long : 1 - part * long;
        const found = boundAt([across + lean * part * part, low[1]! + (high[1]! - low[1]!) * (0.001 + 0.998 * up)], strip, place);
        return found ? [found] : [];
      });
      if (bound.length < 5) return undefined;
      const points = bound.map(({ points, shares }) =>
        points.map(at).reduce((total, point, i) => sum(total, scaled(point, shares[i]!)), [0, 0, 0] as Vector3),
      );
      return { points, bound, width: isUpper ? 0.00013 : 0.00009, random: random(), darkness: 1 };
    }).filter(strand => strand !== undefined);
  });
}

/** Polygons that share points belong to one strip. */
function stripsOf(polygons: Corner[][]): Corner[][][] {
  const stripOf = new Map<number, Corner[][]>();
  for (const polygon of polygons) {
    const touched = [...new Set(polygon.flatMap(([point]) => stripOf.get(point) ?? []))];
    const known = [...new Set(polygon.map(([point]) => stripOf.get(point)).filter(strip => strip !== undefined))];
    const strip = touched.length > 0 ? known.flat() : [];
    strip.push(polygon);
    for (const [point] of strip.flat()) stripOf.set(point, strip);
  }
  return [...new Set(stripOf.values())];
}

/** The three points around a place on the pictures, and how much each counts there. */
function boundAt(on: Vector2, polygons: Corner[][], place: (corner: Corner) => Vector2): Bound | undefined {
  for (const polygon of polygons) {
    for (let i = 2; i < polygon.length; i++) {
      const corners = [polygon[0]!, polygon[i - 1]!, polygon[i]!];
      const [a, b, c] = corners.map(place) as [Vector2, Vector2, Vector2];
      const size = (b[0] - a[0]) * (c[1] - a[1]) - (c[0] - a[0]) * (b[1] - a[1]);
      const second = ((on[0] - a[0]) * (c[1] - a[1]) - (c[0] - a[0]) * (on[1] - a[1])) / size;
      const third = ((b[0] - a[0]) * (on[1] - a[1]) - (on[0] - a[0]) * (b[1] - a[1])) / size;
      if (second >= -1e-6 && third >= -1e-6 && second + third <= 1 + 1e-6) {
        return { points: corners.map(([point]) => point), shares: [1 - second - third, second, third] };
      }
    }
  }
  return undefined;
}

/** `part` is from 0 to 1, and a little beyond on both sides. */
function onLine(line: Vector3[], part: number): Vector3 {
  const at = part * (line.length - 1);
  const first = Math.min(Math.max(Math.floor(at), 0), line.length - 2);
  return sum(scaled(line[first]!, 1 - (at - first)), scaled(line[first + 1]!, at - first));
}

/** From far away only the first of them are drawn, so the first ones have to be from everywhere. */
export function shuffled(strands: Strand[]): Strand[] {
  const random = dice(3);
  const out = [...strands];
  for (let last = out.length - 1; last > 0; last--) {
    const other = Math.floor(random() * (last + 1));
    [out[last], out[other]] = [out[other]!, out[last]!];
  }
  return out;
}

/** Numbers from 0 to 1 that come out the same every time (mulberry32, Tommy Ettinger, public domain). */
export function dice(seed: number): () => number {
  let state = seed;
  return () => {
    state = (state + 0x6d2b79f5) | 0;
    let mixed = Math.imul(state ^ (state >>> 15), 1 | state);
    mixed = (mixed + Math.imul(mixed ^ (mixed >>> 7), 61 | mixed)) ^ mixed;
    return ((mixed ^ (mixed >>> 14)) >>> 0) / 4294967296;
  };
}

const sum = (a: Vector3, b: Vector3): Vector3 => [a[0] + b[0], a[1] + b[1], a[2] + b[2]];
const scaled = ([x, y, z]: Vector3, by: number): Vector3 => [x * by, y * by, z * by];
