// Finds what a ray hits among many triangles, and how much of the sky each point of a body sees.
import { cross, subtract, type Vector3 } from "../../scene/authoring/vectors.ts";

const leaf = 4;
const golden = Math.PI * (3 - Math.sqrt(5));

export type Hit = { far: number; triangle: number; second: number; third: number };

/** Triangles in boxes inside of boxes. Each box is six numbers, and then either two more boxes or a few triangles. */
export class Rays {
  private readonly boxes: number[][] = [];
  private readonly order: Uint32Array;
  private readonly middles: Float32Array;

  constructor(
    private readonly points: Float32Array,
    private readonly corners: Uint32Array,
  ) {
    const count = corners.length / 3;
    this.order = Uint32Array.from({ length: count }, (_, i) => i);
    this.middles = Float32Array.from({ length: count * 3 }, (_, i) => {
      const at = Math.floor(i / 3) * 3;
      return [0, 1, 2].reduce((sum, k) => sum + points[corners[at + k]! * 3 + (i % 3)]!, 0) / 3;
    });
    this.build(0, count);
  }

  /** The nearest triangle in this direction, and where on it: how much its second and third corner count. */
  hit(from: Vector3, along: Vector3, reach: number): Hit | undefined {
    let best: Hit | undefined;
    let far = reach;
    const waiting = [0];
    while (waiting.length > 0) {
      const box = this.boxes[waiting.pop()!]!;
      if (!crosses(box, from, along, far)) continue;
      const [, , , , , , first, count] = box as [number, number, number, number, number, number, number, number];
      if (count === 0) {
        waiting.push(first, box[8]!);
        continue;
      }
      for (let i = first; i < first + count; i++) {
        const found = this.hitTriangle(this.order[i]!, from, along, far);
        if (!found) continue;
        best = found;
        far = found.far;
      }
    }
    return best;
  }

  /** Which way the outside of a triangle looks. It is as long as twice its size. */
  facing(triangle: number): Vector3 {
    const at = (k: number) => {
      const point = this.corners[triangle * 3 + k]! * 3;
      return [this.points[point]!, this.points[point + 1]!, this.points[point + 2]!] as Vector3;
    };
    return cross(subtract(at(1), at(0)), subtract(at(2), at(0)));
  }

  private build(first: number, count: number): number {
    const number = this.boxes.push([]) - 1;
    const low = [Infinity, Infinity, Infinity];
    const high = [-Infinity, -Infinity, -Infinity];
    for (let i = first; i < first + count; i++) {
      for (let k = 0; k < 9; k++) {
        const value = this.points[this.corners[this.order[i]! * 3 + Math.floor(k / 3)]! * 3 + (k % 3)]!;
        low[k % 3] = Math.min(low[k % 3]!, value);
        high[k % 3] = Math.max(high[k % 3]!, value);
      }
    }
    if (count <= leaf) {
      this.boxes[number] = [...low, ...high, first, count];
      return number;
    }

    const size = high.map((value, k) => value - low[k]!);
    const axis = size.indexOf(Math.max(...size));
    this.order.subarray(first, first + count).sort((a, b) => this.middles[a * 3 + axis]! - this.middles[b * 3 + axis]!);
    const half = count >> 1;
    const near = this.build(first, half);
    const rest = this.build(first + half, count - half);
    this.boxes[number] = [...low, ...high, near, 0, rest];
    return number;
  }

  /** As Moeller and Trumbore do it. */
  private hitTriangle(triangle: number, from: Vector3, along: Vector3, reach: number): Hit | undefined {
    const p = this.points;
    const a = this.corners[triangle * 3]! * 3;
    const b = this.corners[triangle * 3 + 1]! * 3;
    const c = this.corners[triangle * 3 + 2]! * 3;
    const ux = p[b]! - p[a]!,
      uy = p[b + 1]! - p[a + 1]!,
      uz = p[b + 2]! - p[a + 2]!;
    const vx = p[c]! - p[a]!,
      vy = p[c + 1]! - p[a + 1]!,
      vz = p[c + 2]! - p[a + 2]!;
    const px = along[1] * vz - along[2] * vy,
      py = along[2] * vx - along[0] * vz,
      pz = along[0] * vy - along[1] * vx;
    const size = ux * px + uy * py + uz * pz;
    if (Math.abs(size) < 1e-14) return undefined;

    const tx = from[0] - p[a]!,
      ty = from[1] - p[a + 1]!,
      tz = from[2] - p[a + 2]!;
    const second = (tx * px + ty * py + tz * pz) / size;
    if (second < 0 || second > 1) return undefined;
    const qx = ty * uz - tz * uy,
      qy = tz * ux - tx * uz,
      qz = tx * uy - ty * ux;
    const third = (along[0] * qx + along[1] * qy + along[2] * qz) / size;
    if (third < 0 || second + third > 1) return undefined;
    const far = (vx * qx + vy * qy + vz * qz) / size;
    return far > 0 && far < reach ? { far, triangle, second, third } : undefined;
  }
}

function crosses(box: number[], from: Vector3, along: Vector3, reach: number): boolean {
  let begin = 0;
  let end = reach;
  for (let k = 0; k < 3; k++) {
    if (along[k] === 0) {
      if (from[k]! < box[k]! || from[k]! > box[k + 3]!) return false;
      continue;
    }
    const one = (box[k]! - from[k]!) / along[k]!;
    const other = (box[k + 3]! - from[k]!) / along[k]!;
    begin = Math.max(begin, Math.min(one, other));
    end = Math.min(end, Math.max(one, other));
  }
  return begin <= end;
}

/** Directions that are spread evenly over a half ball around `up`, more of them where light counts more. */
export function halfBall(up: Vector3, count: number): Vector3[] {
  const [x, y, z] = up;
  const aside: Vector3 = Math.abs(y) < 0.9 ? [z, 0, -x] : [0, -z, y];
  const size = Math.hypot(...aside);
  const [ax, ay, az] = aside.map(value => value / size) as Vector3;
  const [bx, by, bz] = [y * az - z * ay, z * ax - x * az, x * ay - y * ax];
  return Array.from({ length: count }, (_, i) => {
    const radius = Math.sqrt((i + 0.5) / count);
    const height = Math.sqrt(1 - radius * radius);
    const s = Math.cos(i * golden) * radius;
    const t = Math.sin(i * golden) * radius;
    return [ax * s + bx * t + x * height, ay * s + by * t + y * height, az * s + bz * t + z * height] as Vector3;
  });
}

/** Directions that are spread evenly over a whole ball. */
export function ball(count: number): Vector3[] {
  return Array.from({ length: count }, (_, i) => {
    const height = 1 - (2 * i + 1) / count;
    const radius = Math.sqrt(1 - height * height);
    return [Math.cos(i * golden) * radius, height, Math.sin(i * golden) * radius] as Vector3;
  });
}
