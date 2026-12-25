// What skin is like in different places of a face, from the 68 places on it that everybody marks the same way (Multi-PIE).
import { type Vector2, type Vector3 } from "../../scene/authoring/vectors.ts";

/** Each from 0 to 1. */
export type Look = { lips: number; blood: number; dark: number; oil: number };

export interface Marks {
  /** In space, in metres. */
  at: Vector3[];
  /** On the picture that covers the face. */
  on: Vector2[];
}

const noseBridge = 28,
  noseTip = 30,
  chin = 8;
const nostrils = [31, 35],
  ears = [0, 16],
  cheekBones = [2, 14];
const eyes = [
  [36, 37, 38, 39, 40, 41],
  [42, 43, 44, 45, 46, 47],
];
const lowerLids = [
  [39, 40, 41],
  [42, 47, 46],
];
const outerLips = [48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 58, 59];

export function lookOf(at: Vector3, on: Vector2, marks: Marks): Look {
  const mark = (index: number) => marks.at[index]!;
  const near = (place: Vector3, size: number) => Math.exp(-((distance(at, place) / size) ** 2));
  const most = (places: number[], size: number) => Math.max(...places.map(index => near(mark(index), size)));

  const cheeks = eyes.map((eye, side) => middle([middle(eye.map(mark)), mark(side === 0 ? 48 : 54), mark(cheekBones[side]!)]));
  const beside = Math.max(...ears.map(index => (Math.abs(at[0]) > Math.abs(mark(index)[0]) ? near(mark(index), 0.045) : 0)));
  const toRim = Math.min(...eyes.map(eye => toLoop(at, eye.map(mark))));
  const underEyes = Math.max(...lowerLids.map(lid => near(down(middle(lid.map(mark)), 0.007), 0.011)));
  const forehead = up(middle([mark(21), mark(22)]), 0.035);

  return {
    lips: smooth(-0.004, 0.005, insideOf(on, rounded(outerLips.map(index => marks.on[index]!)))),
    blood: Math.min(
      1,
      0.75 * near(mark(noseTip), 0.013) +
        0.6 * most(nostrils, 0.008) +
        0.7 * Math.max(...cheeks.map(cheek => near(cheek, 0.024))) +
        0.9 * beside +
        0.35 * near(mark(chin), 0.016) +
        0.8 * smooth(0.0035, 0.0005, toRim),
    ),
    dark: Math.min(1, 0.8 * underEyes + 0.5 * smooth(0.012, 0.002, toRim)),
    oil: Math.min(
      1,
      near(mark(noseTip), 0.013) + 0.8 * near(mark(noseBridge), 0.014) + 0.75 * near(forehead, 0.035) + 0.35 * near(mark(chin), 0.015),
    ),
  };
}

export function smooth(from: number, to: number, value: number): number {
  const part = Math.min(1, Math.max(0, (value - from) / (to - from)));
  return part * part * (3 - 2 * part);
}

export function distance(a: Vector3, b: Vector3): number {
  return Math.hypot(a[0] - b[0], a[1] - b[1], a[2] - b[2]);
}

export function middle(places: Vector3[]): Vector3 {
  return [0, 1, 2].map(k => places.reduce((sum, place) => sum + place[k]!, 0) / places.length) as Vector3;
}

const up = ([x, y, z]: Vector3, by: number): Vector3 => [x, y + by, z];
const down = (place: Vector3, by: number): Vector3 => up(place, -by);

/** To the nearest place on the line through all of them and back. */
function toLoop(at: Vector3, loop: Vector3[]): number {
  return Math.min(
    ...loop.map((from, i) => {
      const to = loop[(i + 1) % loop.length]!;
      const way = [0, 1, 2].map(k => to[k]! - from[k]!) as Vector3;
      const long = way.reduce((sum, value) => sum + value * value, 0);
      const part = Math.min(1, Math.max(0, way.reduce((sum, value, k) => sum + value * (at[k]! - from[k]!), 0) / long));
      return distance(at, from.map((value, k) => value + way[k]! * part) as Vector3);
    }),
  );
}

/** A soft line through all corners (Catmull and Rom). */
function rounded(corners: Vector2[]): Vector2[] {
  const steps = 6;
  const at = (i: number) => corners[(i + corners.length) % corners.length]!;
  return corners.flatMap((_, i) =>
    Array.from({ length: steps }, (_, step) => {
      const t = step / steps;
      return [0, 1].map(k => {
        const [a, b, c, d] = [at(i - 1)[k]!, at(i)[k]!, at(i + 1)[k]!, at(i + 2)[k]!];
        return b + 0.5 * t * (c - a + t * (2 * a - 5 * b + 4 * c - d + t * (3 * (b - c) + d - a)));
      }) as Vector2;
    }),
  );
}

/** How far inside of the outline, or how far outside of it as a number below zero. */
export function insideOf([x, y]: Vector2, outline: Vector2[]): number {
  let nearest = Infinity;
  let isInside = false;
  outline.forEach(([ax, ay], i) => {
    const [bx, by] = outline[(i + 1) % outline.length]!;
    const part = Math.min(1, Math.max(0, ((x - ax) * (bx - ax) + (y - ay) * (by - ay)) / ((bx - ax) ** 2 + (by - ay) ** 2)));
    nearest = Math.min(nearest, Math.hypot(x - ax - (bx - ax) * part, y - ay - (by - ay) * part));
    if (ay > y !== by > y && x < ((bx - ax) * (y - ay)) / (by - ay) + ax) isInside = !isInside;
  });
  return isInside ? nearest : -nearest;
}
