// Cloth around a body: a sheet of small cells is laid on the skin, cut a little too large as clothes are, and then hangs until it rests.
// The folds come from that. It hangs as Macklin and others do it ("Small Steps in Physics Simulation", 2019).
import { add, cross, dot, length, scale, subtract, unit, type Vector3 } from "../../scene/authoring/vectors.ts";
import { type Holds } from "./body.ts";
import { type Hit } from "./rays.ts";
import { smooth } from "./regions.ts";
import { type Way } from "./ways.ts";

/** What is under a sheet: skin, or other clothes. */
export interface Under {
  /** The first thing on the way whose outside looks towards it. */
  hit(from: Vector3, along: Vector3, reach: number): Hit | undefined;
  holdsAt(triangle: number, second: number, third: number): Holds;
}

export interface Cut {
  /** Where it begins and ends, in metres along the way. */
  from: number;
  to: number;
  /** How long the side of a cell is. */
  cell: number;
  /** How far it is from what is under it, at least. */
  gap: number;
  /** How many times as much cloth there is as what it lies on needs, around and along. */
  around(along: number): number;
  along(along: number): number;
  /** Where it goes straight from one high place to the next, as a skirt does. */
  spans(along: number): boolean;
  /** So far above the skin something holds it down, such as a belt or a cuff. */
  tied(along: number): number | undefined;
  /** Where it is sewn on and does not move. */
  sewn(along: number, around: number): boolean;
  /** How hard it is to bend, from 0 to 1. */
  stiff: number;
  /** How long it hangs. */
  seconds: number;
}

const reach = 0.42;

/** A point for each row and column. The columns close to a ring. */
export class Sheet {
  readonly normals: Float32Array;

  constructor(
    readonly way: Way,
    readonly from: number,
    readonly cell: number,
    readonly rows: number,
    readonly columns: number,
    readonly points: Float32Array,
    readonly holds: Holds[],
  ) {
    this.normals = this.findNormals();
  }

  at(row: number, column: number): number {
    return Math.min(this.rows - 1, Math.max(0, row)) * this.columns + (((column % this.columns) + this.columns) % this.columns);
  }

  point(index: number): Vector3 {
    return [this.points[index * 3]!, this.points[index * 3 + 1]!, this.points[index * 3 + 2]!];
  }

  /** Something between the points, by metres along the way and by the part of the way around. */
  seen(along: number, around: number): { at: Vector3; normal: Vector3; holds: Holds } {
    const row = Math.min(this.rows - 1.001, Math.max(0, (along - this.from) / this.cell));
    const column = around * this.columns;
    const r = Math.floor(row);
    const c = Math.floor(column);
    const shares = [(1 - row + r) * (1 - column + c), (1 - row + r) * (column - c), (row - r) * (1 - column + c), (row - r) * (column - c)];
    const corners = [this.at(r, c), this.at(r, c + 1), this.at(r + 1, c), this.at(r + 1, c + 1)];
    const mixed = (list: Float32Array) =>
      [0, 1, 2].map(k => corners.reduce((sum, corner, i) => sum + list[corner * 3 + k]! * shares[i]!, 0)) as Vector3;
    return {
      at: mixed(this.points),
      normal: unit(mixed(this.normals)),
      holds: mixedHolds(
        corners.map(corner => this.holds[corner]!),
        shares,
      ),
    };
  }

  /** What is stiff and lies on this sheet touches only its folds, and does not follow them. */
  bridged(times: number): Sheet {
    const smoothed = this.points.slice();
    for (let i = 0; i < times; i++) blur(smoothed, 3, this.rows, this.columns);
    const smooth = new Sheet(this.way, this.from, this.cell, this.rows, this.columns, smoothed, this.holds);
    const above = Float32Array.from({ length: this.rows * this.columns }, (_, i) =>
      Math.max(0, dot(subtract(this.point(i), smooth.point(i)), smooth.normal(i))),
    );
    const highest = above.slice();
    const wide = 3;
    for (let row = 0; row < this.rows; row++) {
      for (let column = 0; column < this.columns; column++) {
        let most = 0;
        for (let r = -wide; r <= wide; r++) for (let c = -wide; c <= wide; c++) most = Math.max(most, above[this.at(row + r, column + c)]!);
        highest[this.at(row, column)] = most;
      }
    }
    for (let i = 0; i < 4; i++) blur(highest, 1, this.rows, this.columns);
    const points = smoothed.map((value, i) => value + smooth.normals[i]! * highest[Math.floor(i / 3)]!);
    return new Sheet(this.way, this.from, this.cell, this.rows, this.columns, points, this.holds);
  }

  normal(index: number): Vector3 {
    return [this.normals[index * 3]!, this.normals[index * 3 + 1]!, this.normals[index * 3 + 2]!];
  }

  private findNormals(): Float32Array {
    const out = new Float32Array(this.points.length);
    for (let row = 0; row < this.rows; row++) {
      for (let column = 0; column < this.columns; column++) {
        const down = subtract(this.point(this.at(row + 1, column)), this.point(this.at(row - 1, column)));
        const aside = subtract(this.point(this.at(row, column + 1)), this.point(this.at(row, column - 1)));
        const normal = cross(down, aside);
        out.set(length(normal) > 1e-12 ? unit(normal) : [0, 1, 0], this.at(row, column) * 3);
      }
    }
    return out;
  }
}

/** The same, but its beginning lies on what is there already, as a sleeve that is sewn onto a coat. From `until` on it hangs freely. */
export function laidOver(sheet: Sheet, over: Under, until: number): Sheet {
  const { rows, columns } = sheet;
  // Whatever is deeper inside is seen by nobody.
  const deepest = 0.055;
  const thick = 0.0015;
  const depths = new Float32Array(rows * columns);
  const isInside = new Uint8Array(rows * columns);
  for (let row = 0; sheet.from + row * sheet.cell < until && row < rows; row++) {
    for (let column = 0; column < columns; column++) {
      const index = sheet.at(row, column);
      const normal = sheet.normal(index);
      const far = 0.25;
      const near = over.hit(add(sheet.point(index), scale(normal, deepest)), scale(normal, -1), deepest + thick);
      const isDeep = !near && over.hit(add(sheet.point(index), scale(normal, far)), scale(normal, -1), far - deepest) !== undefined;
      isInside[index] = near ? 1 : 0;
      depths[index] = near ? deepest - near.far : isDeep ? deepest : 0;
    }
  }

  // The line where it goes under must not follow every fold.
  const even = depths.slice();
  for (let i = 0; i < 8; i++) blur(even, 1, rows, columns);
  const high = depths.map((depth, index) => {
    if (!isInside[index]) return 0;
    const along = sheet.from + Math.floor(index / columns) * sheet.cell;
    const fades = smooth(until, until * 0.6, along);
    return (depth + thick) * smooth(deepest * 0.9, deepest * 0.5, even[index]!) * fades;
  });
  const lifts = high.slice();
  for (let i = 0; i < 3; i++) blur(lifts, 1, rows, columns);
  const points = sheet.points.map((value, i) => {
    const index = Math.floor(i / 3);
    return value + sheet.normals[i]! * Math.max(lifts[index]!, high[index]!);
  });
  return new Sheet(sheet.way, sheet.from, sheet.cell, rows, columns, points, sheet.holds);
}

export function hung(way: Way, under: Under, cut: Cut): Sheet {
  const margin = 5;
  const base = laid(way, under, cut, margin);
  const rows = base.rows - 2 * margin;
  const { columns } = base;
  const first = margin * columns;
  const points = new Float32Array(rows * columns * 3);
  const random = randomNumbers(7);
  for (let i = 0; i < rows * columns; i++) {
    const lifted = add(base.point(first + i), scale(base.normal(first + i), cut.gap + (cut.seconds > 0 ? 0.004 * random() : 0)));
    points.set(lifted, i * 3);
  }

  const alongOf = (row: number) => cut.from + row * cut.cell;
  new Hanging(points, rows, columns, base, cut, alongOf).hang();
  return new Sheet(way, cut.from, cut.cell, rows, columns, points, base.holds.slice(first, first + rows * columns));
}

/** The skin as a sheet: where rays from outside meet it. */
function laid(way: Way, under: Under, cut: Cut, margin: number): Sheet {
  const rows = Math.round((cut.to - cut.from) / cut.cell) + 1 + 2 * margin;
  const begin = cut.from - margin * cut.cell;
  const widest = Math.max(
    ...Array.from({ length: 12 }, (_, i) => cut.from + ((cut.to - cut.from) * i) / 11).map(along => {
      const ring = Array.from({ length: 48 }, (_, i) => found(way, under, along, i / 48)?.at).filter(at => at !== undefined);
      return ring.reduce((sum, at, i) => sum + length(subtract(at, ring[(i + 1) % ring.length]!)), 0);
    }),
  );
  const columns = Math.max(16, Math.round(widest / cut.cell));

  const points = new Float32Array(rows * columns * 3);
  const holds: Holds[] = [];
  const alongOf = (row: number) => begin + row * cut.cell;
  const ringAt = (row: number) => Array.from({ length: columns }, (_, column) => found(way, under, alongOf(row), column / columns));
  const rings = Array.from({ length: rows }, (_, row) => ringAt(row));
  const full = rings.flatMap((ring, row) => (ring.some(hit => hit) ? [row] : []));
  if (full.length === 0) throw new Error("there is nothing under a sheet");
  for (let row = 0; row < rows; row++) {
    const along = alongOf(row);
    // Past the end of a limb it goes on as it was.
    const ring = rings[full.reduce((best, other) => (Math.abs(other - row) < Math.abs(best - row) ? other : best))]!;
    const looks = ring.map((_, column) => way.look(along, column / columns));
    let fars = filled(ring.map(hit => hit?.far));
    if (cut.spans(along)) fars = spanned(fars);
    fars.forEach((far, column) => points.set(add(looks[column]!.from, scale(looks[column]!.way, far)), (row * columns + column) * 3));
    const known = ring.map((hit, column) => ({ hit, column })).filter(({ hit }) => hit !== undefined);
    ring.forEach((hit, column) => {
      const apart = (other: number) => Math.min(Math.abs(other - column), columns - Math.abs(other - column));
      const nearest = hit ?? known.reduce((best, other) => (apart(other.column) < apart(best.column) ? other : best)).hit!;
      holds.push(nearest.holds);
    });
  }
  // Rays that just miss an edge must not leave a step.
  for (let i = 0; i < 5; i++) blur(points, 3, rows, columns);
  return new Sheet(way, begin, cut.cell, rows, columns, points, blurredHolds(holds, rows, columns, 6));
}

function found(way: Way, under: Under, along: number, around: number): { at: Vector3; far: number; holds: Holds } | undefined {
  const look = way.look(along, around);
  const hit = under.hit(add(look.from, scale(look.way, reach)), scale(look.way, -1), reach);
  if (!hit) return undefined;
  const far = reach - hit.far;
  return { at: add(look.from, scale(look.way, far)), far, holds: under.holdsAt(hit.triangle, hit.second, hit.third) };
}

/** Where a ray met nothing, a straight line goes from one side of the hole to the other. */
function filled(fars: (number | undefined)[]): number[] {
  const count = fars.length;
  const known = fars.flatMap((far, i) => (far === undefined ? [] : [i]));
  return fars.map((far, i) => {
    if (far !== undefined) return far;
    const before = known.findLast(k => k < i) ?? known.at(-1)! - count;
    const behind = known.find(k => k > i) ?? known[0]! + count;
    return onLine(fars[(before + count) % count]!, fars[behind % count]!, before, behind, i, count);
  });
}

/** How far a line between two places of a ring is from its middle, seen in a direction between them. */
function onLine(a: number, b: number, from: number, to: number, at: number, count: number): number {
  const angle = (steps: number) => (steps / count) * 2 * Math.PI;
  const whole = angle(to - from);
  if (whole >= Math.PI * 0.9) return a + ((b - a) * (at - from)) / (to - from);
  return (a * b * Math.sin(whole)) / (a * Math.sin(angle(at - from)) + b * Math.sin(angle(to - at)));
}

/** The shortest line around everything. */
function spanned(fars: number[]): number[] {
  const count = fars.length;
  const place = (i: number) => {
    const angle = (i / count) * 2 * Math.PI;
    return [Math.sin(angle) * fars[i]!, Math.cos(angle) * fars[i]!] as const;
  };
  const order = Array.from({ length: count }, (_, i) => i);
  const start = order.reduce((best, i) => (fars[i]! > fars[best]! ? i : best));
  const hull: number[] = [];
  const turns = (a: number, b: number, c: number) => {
    const [[ax, ay], [bx, by], [cx, cy]] = [place(a % count), place(b % count), place(c % count)];
    return (bx - ax) * (cy - ay) - (by - ay) * (cx - ax);
  };
  for (let i = start; i <= start + count; i++) {
    while (hull.length >= 2 && turns(hull.at(-2)!, hull.at(-1)!, i) >= 0) hull.pop();
    hull.push(i);
  }
  const out = fars.slice();
  hull.slice(1).forEach((to, k) => {
    const from = hull[k]!;
    for (let i = from + 1; i < to; i++) {
      out[i % count] = Math.max(fars[i % count]!, onLine(fars[from % count]!, fars[to % count]!, from, to, i, count));
    }
  });
  return out;
}

/** Each point as the mean of itself and its neighbours. */
function blur(list: Float32Array, width: number, rows: number, columns: number): void {
  const old = list.slice();
  for (let row = 0; row < rows; row++) {
    const above = Math.max(0, row - 1) * columns;
    const below = Math.min(rows - 1, row + 1) * columns;
    for (let column = 0; column < columns; column++) {
      const here = row * columns + column;
      const left = row * columns + ((column + columns - 1) % columns);
      const right = row * columns + ((column + 1) % columns);
      const isEdge = row === 0 || row === rows - 1;
      for (let k = 0; k < width; k++) {
        const aside = old[left * width + k]! + old[right * width + k]!;
        const upright = isEdge ? 2 * old[here * width + k]! : old[(above + column) * width + k]! + old[(below + column) * width + k]!;
        list[here * width + k] = old[here * width + k]! * 0.5 + (aside + upright) * 0.125;
      }
    }
  }
}

function blurredHolds(holds: Holds[], rows: number, columns: number, times: number): Holds[] {
  const names = [...new Set(holds.flatMap(hold => Object.keys(hold)))];
  const list = new Float32Array(holds.length * names.length);
  holds.forEach((hold, i) => names.forEach((name, k) => (list[i * names.length + k] = hold[name] ?? 0)));
  for (let i = 0; i < times; i++) blur(list, names.length, rows, columns);
  return holds.map((_, i) => Object.fromEntries(names.map((name, k) => [name, list[i * names.length + k]!])));
}

export function mixedHolds(holds: Holds[], shares: number[]): Holds {
  const out: Holds = {};
  holds.forEach((hold, i) => {
    for (const [name, share] of Object.entries(hold)) out[name] = (out[name] ?? 0) + share * shares[i]!;
  });
  return out;
}

const steps_per_second = 600;
const gravity = 9.8;

class Hanging {
  private readonly before: Float32Array;
  private readonly speeds: Float32Array;
  private readonly moves: Float32Array;
  /** What each point must stay above: a place, and the way out of it. */
  private readonly ground: Float32Array;
  private readonly links: { a: Uint32Array; b: Uint32Array; long: Float32Array; soft: Float32Array };

  constructor(
    private readonly points: Float32Array,
    private readonly rows: number,
    private readonly columns: number,
    private readonly base: Sheet,
    private readonly cut: Cut,
    private readonly alongOf: (row: number) => number,
  ) {
    this.before = points.slice();
    this.speeds = new Float32Array(points.length);
    this.ground = new Float32Array(rows * columns * 6);
    this.moves = Float32Array.from({ length: rows * columns }, (_, i) =>
      cut.sewn(alongOf(Math.floor(i / columns)), (i % columns) / columns) ? 0 : 1,
    );
    this.links = this.sewLinks();
  }

  hang(): void {
    const count = Math.round(this.cut.seconds * steps_per_second);
    for (let step = 0; step < count; step++) {
      if (step % 12 === 0) this.findGround();
      this.fall(1 / steps_per_second);
      this.pull();
      this.stayOutside();
      this.settle(steps_per_second, step > count * 0.7 ? 0.97 : 0.995);
    }
  }

  private sewLinks() {
    const a: number[] = [];
    const b: number[] = [];
    const long: number[] = [];
    const soft: number[] = [];
    const { rows, columns, cut } = this;
    const far = (i: number, j: number) => Math.hypot(...[0, 1, 2].map(k => this.points[i * 3 + k]! - this.points[j * 3 + k]!));
    const link = (i: number, j: number, size: number, softness: number) => {
      a.push(i);
      b.push(j);
      long.push(size);
      soft.push(softness);
    };
    const bends = 60 * (1 - cut.stiff) ** 2 + 1;
    for (let row = 0; row < rows; row++) {
      const along = this.alongOf(row);
      const wide = cut.around(along);
      const high = cut.along(along);
      for (let column = 0; column < columns; column++) {
        const here = row * columns + column;
        const right = row * columns + ((column + 1) % columns);
        const further = row * columns + ((column + 2) % columns);
        link(here, right, far(here, right) * wide, 0);
        link(here, further, far(here, further) * wide, bends);
        if (row + 1 < rows) {
          link(here, here + columns, far(here, here + columns) * high, 0);
          const [one, other] = [far(here, right) * wide, far(here, here + columns) * high];
          const slant = Math.hypot(one, other);
          link(here, right + columns, slant, 1.5);
          link(right, here + columns, slant, 1.5);
        }
        if (row + 2 < rows) link(here, here + 2 * columns, far(here, here + 2 * columns) * high, bends);
      }
    }
    // In a mixed order no side is pulled first.
    const order = a.map((_, i) => i);
    const random = randomNumbers(3);
    for (let i = order.length - 1; i > 0; i--) {
      const j = Math.floor(random() * (i + 1));
      [order[i], order[j]] = [order[j]!, order[i]!];
    }
    return {
      a: Uint32Array.from(order, i => a[i]!),
      b: Uint32Array.from(order, i => b[i]!),
      long: Float32Array.from(order, i => long[i]!),
      soft: Float32Array.from(order, i => soft[i]!),
    };
  }

  private fall(dt: number): void {
    const { points, before, speeds, moves } = this;
    for (let i = 0; i < moves.length; i++) {
      speeds[i * 3 + 1]! -= gravity * dt * moves[i]!;
      for (let k = i * 3; k < i * 3 + 3; k++) {
        before[k] = points[k]!;
        points[k]! += speeds[k]! * dt * moves[i]!;
      }
    }
  }

  private pull(): void {
    const { points, moves } = this;
    const { a, b, long, soft } = this.links;
    for (let i = 0; i < a.length; i++) {
      const p = a[i]! * 3;
      const q = b[i]! * 3;
      const [mp, mq] = [moves[a[i]!]!, moves[b[i]!]!];
      if (mp + mq === 0) continue;
      const x = points[q]! - points[p]!;
      const y = points[q + 1]! - points[p + 1]!;
      const z = points[q + 2]! - points[p + 2]!;
      const far = Math.sqrt(x * x + y * y + z * z) + 1e-9;
      const by = (far - long[i]!) / far / (mp + mq + soft[i]!);
      points[p]! += x * by * mp;
      points[p + 1]! += y * by * mp;
      points[p + 2]! += z * by * mp;
      points[q]! -= x * by * mq;
      points[q + 1]! -= y * by * mq;
      points[q + 2]! -= z * by * mq;
    }
  }

  private findGround(): void {
    const { points, ground, base, moves } = this;
    for (let i = 0; i < moves.length; i++) {
      const at: Vector3 = [points[i * 3]!, points[i * 3 + 1]!, points[i * 3 + 2]!];
      const spot = base.way.spot(at);
      const under = base.seen(spot.along, spot.around);
      ground.set(under.at, i * 6);
      ground.set(under.normal, i * 6 + 3);
    }
  }

  private stayOutside(): void {
    const { points, before, ground, cut, moves } = this;
    for (let i = 0; i < moves.length; i++) {
      if (moves[i] === 0) continue;
      const p = i * 3;
      const g = i * 6;
      const [nx, ny, nz] = [ground[g + 3]!, ground[g + 4]!, ground[g + 5]!];
      const high = (points[p]! - ground[g]!) * nx + (points[p + 1]! - ground[g + 1]!) * ny + (points[p + 2]! - ground[g + 2]!) * nz;
      const most = cut.tied(this.alongOf(Math.floor(i / this.columns)));
      const goal = high < cut.gap ? cut.gap : most !== undefined && high > most ? most : high;
      if (goal === high) continue;
      points[p]! += nx * (goal - high);
      points[p + 1]! += ny * (goal - high);
      points[p + 2]! += nz * (goal - high);
      // It sticks a little to what it lies on.
      const rubs = most === undefined ? 0.4 : 0.9;
      const moved = [points[p]! - before[p]!, points[p + 1]! - before[p + 1]!, points[p + 2]! - before[p + 2]!] as const;
      const out = moved[0] * nx + moved[1] * ny + moved[2] * nz;
      points[p]! -= (moved[0] - nx * out) * rubs;
      points[p + 1]! -= (moved[1] - ny * out) * rubs;
      points[p + 2]! -= (moved[2] - nz * out) * rubs;
    }
  }

  private settle(per_second: number, keeps: number): void {
    const { points, before, speeds } = this;
    for (let k = 0; k < points.length; k++) speeds[k] = (points[k]! - before[k]!) * per_second * keeps;
  }
}

/** The same ones every time (mulberry32). */
function randomNumbers(seed: number): () => number {
  let state = seed;
  return () => {
    state = (state + 0x6d2b79f5) | 0;
    let mixed = Math.imul(state ^ (state >>> 15), 1 | state);
    mixed = (mixed + Math.imul(mixed ^ (mixed >>> 7), 61 | mixed)) ^ mixed;
    return ((mixed ^ (mixed >>> 14)) >>> 0) / 4294967296;
  };
}
