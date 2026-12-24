// Builds maps from code: every shape is drawn, stops players and bullets, and catches light.
import { Bytes, putVertex, writePack, type V3 } from "./pack.ts";

/** Must match the kinds in shaders/room.slang. */
export const KINDS = [
  "plaster",
  "brick",
  "concrete",
  "wood",
  "metal",
  "gravel",
  "dirt",
  "crate",
  "door",
  "barrel",
  "fence",
  "tiles",
] as const;
export interface Look {
  kind: (typeof KINDS)[number];
  tint: V3;
}
export const look = (kind: Look["kind"], r: number, g: number, b: number): Look => ({ kind, tint: [r, g, b] });

const sub = (a: V3, b: V3): V3 => [a[0] - b[0], a[1] - b[1], a[2] - b[2]];
const dot = (a: V3, b: V3) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
const cross = (a: V3, b: V3): V3 => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
const unit = (v: V3): V3 => v.map(x => x / Math.hypot(...v)) as V3;

export interface Opening {
  at: number;
  width: number;
  bottom?: number;
  top: number;
  arch?: boolean;
}

export class Level {
  private vertices = new Bytes();
  private count = 0;
  private solids = new Bytes();
  private faces = new Bytes();
  private spawns = new Bytes();
  private lamps = new Bytes();
  private groups = new Map<string, { look: Look; list: number[] }>();

  /** A shape without dents, from its flat sides. The order of the corners does not matter. */
  shape(sides: V3[][], look: Look, through = false): void {
    const all = sides.flat();
    const middle = [0, 1, 2].map(k => all.reduce((sum, p) => sum + p[k]!, 0) / all.length) as V3;
    const key = JSON.stringify(look);
    if (!this.groups.has(key)) this.groups.set(key, { look, list: [] });
    const list = this.groups.get(key)!.list;
    const first = this.faces.size / 16;
    for (const corners of sides) {
      let n = unit(cross(sub(corners[1]!, corners[0]!), sub(corners[2]!, corners[0]!)));
      const ordered = [...corners];
      if (dot(n, sub(corners[0]!, middle)) < 0) {
        n = n.map(x => -x) as V3;
        ordered.reverse();
      }
      const fitted = look.kind === "crate" || look.kind === "door";
      const square: [number, number][] = [
        [0, 0],
        [0, 1],
        [1, 1],
        [1, 0],
      ];
      ordered.forEach((p, i) => {
        const across: [number, number] =
          Math.abs(n[1]) > 0.7 ? [p[0], p[2]] : Math.abs(n[0]) > Math.abs(n[2]) ? [p[2], -p[1]] : [p[0], -p[1]];
        putVertex(this.vertices, { position: p, normal: n, uv: fitted && ordered.length === 4 ? square[i]! : across });
      });
      for (let i = 2; i < ordered.length; i++) list.push(this.count, this.count + i - 1, this.count + i);
      this.count += ordered.length;
      this.faces.f32(...n, dot(n, ordered[0]!));
    }
    if (through) return;
    const low = [0, 1, 2].map(k => Math.min(...all.map(p => p[k]!))),
      high = [0, 1, 2].map(k => Math.max(...all.map(p => p[k]!)));
    this.solids
      .f32(...low)
      .u32(first)
      .f32(...high)
      .u32(sides.length);
  }

  /** A flat outline pushed from height `low` to `high`. */
  column(outline: [number, number][], low: number, high: number, look: Look, through = false): void {
    const ring = (y: number) => outline.map(([x, z]): V3 => [x, y, z]);
    const [a, b] = [ring(low), ring(high)];
    this.shape(
      [
        a,
        b,
        ...outline.map((_, i) => {
          const j = (i + 1) % outline.length;
          return [a[i]!, a[j]!, b[j]!, b[i]!];
        }),
      ],
      look,
      through,
    );
  }
  /** From one corner to the opposite one. */
  block(from: V3, to: V3, look: Look, through = false): void {
    const [x0, x1] = [Math.min(from[0], to[0]), Math.max(from[0], to[0])],
      [z0, z1] = [Math.min(from[2], to[2]), Math.max(from[2], to[2])];
    this.column(
      [
        [x0, z0],
        [x1, z0],
        [x1, z1],
        [x0, z1],
      ],
      Math.min(from[1], to[1]),
      Math.max(from[1], to[1]),
      look,
      through,
    );
  }
  /** Standing on `foot`, turned by `yaw`. */
  box(foot: V3, size: V3, look: Look, yaw = 0): void {
    const [s, c] = [Math.sin(yaw), Math.cos(yaw)],
      [w, d] = [size[0] / 2, size[2] / 2];
    this.column(
      [
        [-w, -d],
        [w, -d],
        [w, d],
        [-w, d],
      ].map(([x, z]): [number, number] => [foot[0] + c * x! + s * z!, foot[2] - s * x! + c * z!]),
      foot[1],
      foot[1] + size[1],
      look,
    );
  }
  round(foot: V3, radius: number, height: number, look: Look, sides = 12): void {
    this.column(
      Array.from({ length: sides }, (_, i): [number, number] => [
        foot[0] + Math.cos((i / sides) * 2 * Math.PI) * radius,
        foot[2] + Math.sin((i / sides) * 2 * Math.PI) * radius,
      ]),
      foot[1],
      foot[1] + height,
      look,
    );
  }
  /** A straight beam between two points. */
  beam(a: V3, b: V3, thick: number, look: Look): void {
    const along = unit(sub(b, a)),
      side = unit(cross(along, Math.abs(along[1]) > 0.9 ? [1, 0, 0] : [0, 1, 0])),
      up = cross(side, along);
    const end = (p: V3) =>
      [
        [-1, -1],
        [1, -1],
        [1, 1],
        [-1, 1],
      ].map(([i, j]) => p.map((v, k) => v + ((side[k]! * i! + up[k]! * j!) * thick) / 2) as V3);
    const [p, q] = [end(a), end(b)];
    this.shape([p, q, ...p.map((_, i) => [p[i]!, p[(i + 1) % 4]!, q[(i + 1) % 4]!, q[i]!])], look);
  }
  /** Steps from `foot`, going up along x or z. `run` is how far each step goes, and its sign is the direction. */
  stairs(foot: V3, along: "x" | "z", width: number, steps: number, rise: number, run: number, look: Look): void {
    for (let i = 0; i < steps; i++) {
      const near = i * run,
        far = (i + 1) * run,
        top = foot[1] + (i + 1) * rise,
        bottom = Math.max(foot[1], top - rise * 2.2);
      if (along === "x") this.block([foot[0] + near, bottom, foot[2] - width / 2], [foot[0] + far, top, foot[2] + width / 2], look);
      else this.block([foot[0] - width / 2, bottom, foot[2] + near], [foot[0] + width / 2, top, foot[2] + far], look);
    }
  }
  /** A wall with doors, windows and arches in it. `at` is the middle of an opening, measured from the start. */
  wall(from: [number, number], to: [number, number], low: number, high: number, thick: number, look: Look, openings: Opening[] = []): void {
    const far = Math.hypot(to[0] - from[0], to[1] - from[1]),
      d = [(to[0] - from[0]) / far, (to[1] - from[1]) / far] as const;
    // `a` goes along the wall and `y` up.
    const slab = (outline: [number, number][]) => {
      const side = (t: number) => outline.map(([a, y]): V3 => [from[0] + d[0] * a - d[1] * t, y, from[1] + d[1] * a + d[0] * t]);
      const [p, q] = [side(-thick / 2), side(thick / 2)];
      this.shape([p, q, ...p.map((_, i) => [p[i]!, p[(i + 1) % p.length]!, q[(i + 1) % p.length]!, q[i]!])], look);
    };
    const rect = (a: number, b: number, y0: number, y1: number) => {
      if (b - a > 1e-3 && y1 - y0 > 1e-3)
        slab([
          [a, y0],
          [b, y0],
          [b, y1],
          [a, y1],
        ]);
    };
    let done = 0;
    for (const o of [...openings].sort((x, y) => x.at - y.at)) {
      const [a, b] = [o.at - o.width / 2, o.at + o.width / 2];
      if (a < done - 1e-6 || b > far + 1e-6) throw new Error(`the opening at ${o.at} does not fit`);
      rect(done, a, low, high);
      rect(a, b, low, low + (o.bottom ?? 0));
      const top = low + o.top;
      if (!o.arch) rect(a, b, top, high);
      else {
        const radius = o.width / 2,
          spring = top - radius,
          n = 8;
        const point = (i: number): [number, number] => [
          o.at - Math.cos((i / n) * Math.PI) * radius,
          spring + Math.sin((i / n) * Math.PI) * radius,
        ];
        for (let i = 0; i < n; i++) slab([point(i), point(i + 1), [point(i + 1)[0], high], [point(i)[0], high]]);
      }
      done = b;
    }
    rect(done, far, low, high);
  }

  /** `team` 0 is for everyone. The place is where the feet go. */
  spawn(feet: V3, yaw: number, team = 0): void {
    this.spawns.f32(feet[0], feet[1] + 0.92, feet[2], yaw).u32(team, 0, 0, 0);
  }
  lamp(at: V3, reach: number): void {
    this.lamps.f32(...at, reach);
  }

  async write(path: string): Promise<void> {
    const indices = new Bytes(),
      parts = new Bytes(),
      material = new Bytes();
    let first = 0,
      i = 0;
    for (const { look, list } of this.groups.values()) {
      for (const v of list) indices.u32(v);
      parts.u32(first, list.length, i++, 0);
      material.f32(...look.tint).u32(KINDS.indexOf(look.kind));
      first += list.length;
    }
    const { vertices, solids, faces, spawns, lamps } = this;
    const size = await writePack(path, { vertices, indices, parts, material, solids, faces, spawns, lamps });
    console.log(
      `${path}: ${first / 3} triangles, ${solids.size / 32} solid parts, ${this.groups.size} materials, ${spawns.size / 32} starting places, ${(size / 1024).toFixed(0)} KB`,
    );
  }
}
