// What people wear, for a game to put together: sheets of cloth that hang from the body, patches and bands that lie on them, and hard
// things that one bone carries. Sizes are in metres.
import { add, cross, dot, length, scale, subtract, unit, type Vector2, type Vector3 } from "../../scene/authoring/vectors.ts";
import { type Holds, type Naked } from "./body.ts";
import { Rays } from "./rays.ts";
import { smooth } from "./regions.ts";
import { type Corner } from "./shapes.ts";
import { hung, laidOver, mixedHolds, type Cut, type Sheet, type Under } from "./sheets.ts";
import { throughJoints, throughTrunk, type Way } from "./ways.ts";

/** What something is made of: the name of a scanned material and how many metres it shows, or the name of a surface that the engine makes. */
export interface Stuff {
  scan?: { name: string; wide: number };
  surface?: string;
  /** As it looks on a screen, from 0 to 1. */
  color: Vector3;
}

/** What makes one face different from another. */
export interface Somebody {
  /** How far it goes along with each of the kit's people, the strongest first. Most are between -1.5 and 1.5. */
  mix: number[];
  /** Each from 0 to 1, as `Features` in people/layout.zig says. */
  features: {
    tone: number;
    freckles: number;
    blush: number;
    oil: number;
    iris: Vector3;
    hair: Vector3;
    beard: number;
    age: number;
    dirt: number;
  };
}

/** What somebody wears. A game has one for each kind of person in it. */
export interface Outfit {
  /** Whose faces these clothes are seen with. */
  people: Somebody[];
  /** How far the soles lift the feet. */
  raised: number;
  dress(body: Dressing): void;
}

/** Triangles of one stuff. */
export class Piece {
  readonly points: number[] = [];
  readonly normals: number[] = [];
  /** In metres. */
  readonly places: number[] = [];
  readonly holds: Holds[] = [];
  readonly corners: number[] = [];

  constructor(readonly stuff: Stuff) {}

  add(at: Vector3, normal: Vector3, place: Vector2, holds: Holds): number {
    this.points.push(...at);
    this.normals.push(...normal);
    this.places.push(...place);
    return this.holds.push(holds) - 1;
  }

  /** A net of points, row by row. What is ahead of a row and what follows in it turn to the outside. */
  net(
    rows: number,
    columns: number,
    closed: boolean,
    make: (row: number, column: number) => { at: Vector3; place: Vector2; holds: Holds },
  ): void {
    const made = Array.from({ length: rows }, (_, row) => Array.from({ length: columns }, (_, column) => make(row, column)));
    const wrap = (column: number) => (closed ? (column + columns - 1) % (columns - 1) : Math.min(columns - 1, Math.max(0, column)));
    const at = (row: number, column: number) => made[Math.min(rows - 1, Math.max(0, row))]![wrap(column)]!.at;
    const first = this.holds.length;
    made.forEach((points, row) =>
      points.forEach(({ at: here, place, holds }, column) => {
        const down = subtract(at(row + 1, column), at(row - 1, column));
        const aside = subtract(at(row, column + 1), at(row, column - 1));
        const normal = cross(down, aside);
        this.add(here, length(normal) > 1e-14 ? unit(normal) : [0, 1, 0], place, holds);
      }),
    );
    for (let row = 0; row + 1 < rows; row++) {
      for (let column = 0; column + 1 < columns; column++) {
        const a = first + row * columns + column;
        this.corners.push(a, a + columns, a + 1, a + 1, a + columns, a + columns + 1);
      }
    }
  }
}

/** Where on a sheet: metres along its way, and the part of the way around it. */
export type Spot = [along: number, around: number];

const armBones = /Arm|Hand|Index|Middle|Ring|Little|Thumb/;
const legBones = /Leg|Foot|Toes/;

/** A body that is being dressed. Every sheet lies on what was put on before it. */
export class Dressing {
  readonly pieces: Piece[] = [];

  /** `head` is the skin of a head that takes the place of that of the body. */
  constructor(
    readonly naked: Naked,
    private readonly head: Under,
  ) {}

  joint(name: string): Vector3 {
    return this.naked.joints.get(name)!;
  }

  /** From the collar down to so far above the ground. */
  trunk(hem: number, collar = { wide: 0.07, tilt: 0.5 }): Way {
    const [, y, z] = this.joint("neck");
    const chest: Vector3 = [0, this.joint("leftUpperArm")[1] - 0.05, this.joint("upperChest")[2]];
    return throughTrunk({ at: [0, y - 0.012, z + 0.008], ...collar }, chest, hem);
  }

  arm(side: "left" | "right"): Way {
    return throughJoints([this.joint(`${side}UpperArm`), this.joint(`${side}LowerArm`), this.joint(`${side}Hand`)], [0, 0, 1]);
  }

  leg(side: "left" | "right"): Way {
    return throughJoints([this.joint(`${side}UpperLeg`), this.joint(`${side}LowerLeg`), this.joint(`${side}Foot`)], [0, 0, 1]);
  }

  /** Around a head from ear to ear, with its beginning below the chin. It goes from the back to the front, leaning by `tilt`. */
  around(tilt: number): Way {
    const [, y, z] = this.joint("head");
    const middle: Vector3 = [0, y + 0.06, z + 0.01];
    const way: Vector3 = [0, Math.sin(tilt), Math.cos(tilt)];
    return throughJoints([subtract(middle, scale(way, 0.1)), add(middle, scale(way, 0.1))], [0, -1, 0]);
  }

  /** How far along a trunk or a leg something is that is so high. */
  static alongTo(way: Way, height: number): number {
    // Nearer with each step, because a leg does not go straight down.
    let along = way.long / 2;
    for (let i = 0; i < 8; i++) along += way.look(along, 0).from[1] - height;
    return along;
  }

  /** The same, but nothing moves with the hand or the foot. A sleeve ends at a wrist and stays where it is when that bends. */
  limb(part: "leftArm" | "rightArm" | "leftLeg" | "rightLeg"): Under {
    const [side, isArm] = [part.replace(/(Arm|Leg)$/, ""), part.endsWith("Arm")];
    const last = `${side}Lower${isArm ? "Arm" : "Leg"}`;
    const beyond = isArm ? /Hand|Index|Middle|Ring|Little|Thumb/ : /Foot|Toes/;
    const skin = this.skin(part);
    return {
      ...skin,
      holdsAt(triangle, second, third) {
        const out: Holds = {};
        for (const [name, share] of Object.entries(skin.holdsAt(triangle, second, third))) {
          const own = beyond.test(name) ? last : name;
          out[own] = (out[own] ?? 0) + share;
        }
        return out;
      },
    };
  }

  /** The skin of the trunk, of the head, or of one arm or leg. */
  skin(part: "trunk" | "head" | "leftArm" | "rightArm" | "leftLeg" | "rightLeg"): Under {
    if (part === "head") return this.head;
    const bones = part === "trunk" ? armBones : part.endsWith("Arm") ? armBones : legBones;
    const side = part === "trunk" ? "" : part.replace(/(Arm|Leg)$/, "");
    const share = (point: number) =>
      Object.entries(this.naked.holds[point]!).reduce(
        (sum, [name, value]) => sum + (bones.test(name) && name.startsWith(side) ? value : 0),
        0,
      );
    const { polygons, points, holds } = this.naked;
    const isTrunk = (point: number) => share(point) < 0.5 && (holds[point]!.head ?? 0) < 0.2;
    const kept = polygons.filter(polygon =>
      part === "trunk" ? polygon.every(([point]) => isTrunk(point)) : polygon.some(([point]) => share(point) > 0.12),
    );
    return underOf(points, Uint32Array.from(kept.flatMap(polygon => fanned(polygon.map(([point]) => point)))), holds);
  }

  /** What was put on already. */
  worn(...pieces: Piece[]): Under {
    return wornBy(pieces);
  }

  start(stuff: Stuff): Piece {
    const piece = new Piece(stuff);
    this.pieces.push(piece);
    return piece;
  }
}

/** The skin of a head. All of it moves with the head. */
export function skinOf(points: Float32Array, polygons: Corner[][]): Under {
  const corners = Uint32Array.from(polygons.flatMap(polygon => fanned(polygon.map(([point]) => point))));
  return { ...underOf(points, corners, []), holdsAt: () => ({ head: 1 }) };
}

/** The outside of clothes. */
export function wornBy(pieces: Piece[]): Under {
  return underOf(
    ...joined(pieces),
    pieces.flatMap(piece => piece.holds),
  );
}

/** Whether somebody who looks out from inside of the clothes sees them. */
export function insideOf(pieces: Piece[]): (from: Vector3, along: Vector3, reach: number) => boolean {
  const rays = new Rays(...joined(pieces));
  return (from, along, reach) => {
    const hit = rays.hit(from, along, reach);
    return hit !== undefined && dot(rays.facing(hit.triangle), along) > 0;
  };
}

/** All of them as one, for rays. */
export function joined(pieces: Piece[]): [points: Float32Array, corners: Uint32Array] {
  let first = 0;
  const corners = pieces.flatMap(piece => {
    const moved = piece.corners.map(corner => corner + first);
    first += piece.holds.length;
    return moved;
  });
  return [Float32Array.from(pieces.flatMap(piece => piece.points)), Uint32Array.from(corners)];
}

function underOf(points: Float32Array, corners: Uint32Array, holds: Holds[]): Under {
  const rays = new Rays(points, corners);
  return {
    hit(from, along, reach) {
      const hit = rays.hit(from, along, reach);
      // Through a hole one sees the inside of the other side.
      return hit && dot(rays.facing(hit.triangle), along) < 0 ? hit : undefined;
    },
    holdsAt: (triangle, second, third) =>
      mixedHolds(
        [0, 1, 2].map(k => holds[corners[triangle * 3 + k]!]!),
        [1 - second - third, second, third],
      ),
  };
}

/** Whatever is nearest to the outside. */
export function both(one: Under, other: Under): Under {
  const count = 1 << 24;
  return {
    hit(from, along, reach) {
      const a = one.hit(from, along, reach);
      const b = other.hit(from, along, a?.far ?? reach);
      return b ? { ...b, triangle: b.triangle + count } : a;
    },
    holdsAt: (triangle, second, third) =>
      triangle >= count ? other.holdsAt(triangle - count, second, third) : one.holdsAt(triangle, second, third),
  };
}

const usual: Omit<Cut, "from" | "to"> = {
  cell: 0.009,
  gap: 0.008,
  around: () => 1.1,
  along: () => 1.05,
  spans: () => false,
  tied: () => undefined,
  sewn: () => false,
  stiff: 0.75,
  seconds: 1.6,
};

/** Hangs a sheet. The ends are turned in, `inside` says how far. With `sewnOn` its beginning lies on something, up to so far along. */
export function cloth(
  piece: Piece,
  way: Way,
  under: Under,
  cut: Partial<Cut> & { from: number; to: number },
  inside = 0.025,
  sewnOn?: { over: Under; until: number },
): Sheet {
  const free = hung(way, under, { ...usual, ...cut });
  const sheet = sewnOn ? laidOver(free, sewnOn.over, sewnOn.until) : free;
  const turned = Math.round(inside / sheet.cell);
  const thick = 0.0025;
  const wide = sheet.columns * sheet.cell;
  piece.net(sheet.rows + 2 * turned, sheet.columns + 1, true, (row, column) => {
    const on = row - turned;
    const real = on < 0 ? -on : on >= sheet.rows ? 2 * sheet.rows - 2 - on : on;
    const isInside = real !== on;
    const index = sheet.at(real, column);
    const at = isInside ? subtract(sheet.point(index), scale(sheet.normal(index), thick)) : sheet.point(index);
    return { at, place: [(column / sheet.columns) * wide, -on * sheet.cell], holds: sheet.holds[index]! };
  });
  return sheet;
}

/** A piece of cloth or leather that is sewn onto a sheet, such as a pocket. Its edges are round. */
export function patch(piece: Piece, sheet: Sheet, middle: Spot, size: Vector2, thick: number, lift = 0): void {
  const [wide, high] = size;
  const cell = Math.min(0.008, wide / 6, high / 6);
  const edge = Math.min(thick * 1.5, wide / 4, high / 4);
  const steps = (long: number) => [0, 0, 0.35 * edge, edge, ...inner(edge, long - edge, cell), long - edge, long - 0.35 * edge, long, long];
  const [ups, asides] = [steps(high), steps(wide)];
  const around = girth(sheet, middle[0]);
  const last = (list: number[], i: number) => i === 0 || i === list.length - 1;
  const roundness = (list: number[], i: number) => {
    const near = Math.min(list[i]!, list.at(-1)! - list[i]!, edge) / edge;
    return Math.sqrt(1 - (1 - near) ** 2);
  };
  piece.net(ups.length, asides.length, false, (row, column) => {
    const seen = sheet.seen(middle[0] + ups[row]! - high / 2, middle[1] + (asides[column]! - wide / 2) / around);
    const isUnder = last(ups, row) || last(asides, column);
    const above = isUnder ? -0.004 : lift + thick * (0.25 + 0.75 * Math.min(roundness(ups, row), roundness(asides, column)));
    return { at: add(seen.at, scale(seen.normal, above)), place: [asides[column]!, -ups[row]!], holds: seen.holds };
  });
}

function inner(from: number, to: number, cell: number): number[] {
  const count = Math.max(1, Math.round((to - from) / cell));
  return Array.from({ length: count - 1 }, (_, i) => from + ((to - from) * (i + 1)) / count);
}

/** How long a ring of the sheet is there. */
export function girth(sheet: Sheet, along: number): number {
  const row = Math.round((along - sheet.from) / sheet.cell);
  let sum = 0;
  for (let column = 0; column < sheet.columns; column++) {
    sum += length(subtract(sheet.point(sheet.at(row, column + 1)), sheet.point(sheet.at(row, column))));
  }
  return sum;
}

/** A belt or a strap: it follows a line over a sheet and all that lies on it, and is flat across. With `closed` it ends where it begins. */
export function band(piece: Piece, sheet: Sheet, over: Under, line: Spot[], wide: number, thick: number, closed = false): void {
  const steps = 14;
  const count = line.length - (closed ? 0 : 1);
  const spots: Spot[] = [];
  for (let i = 0; i < count; i++) {
    const [a, b] = [line[i]!, line[(i + 1) % line.length]!];
    const [before, behind] = [line[i - 1] ?? (closed ? line.at(-1)! : a), line[i + 2] ?? (closed ? line[(i + 2) % line.length]! : b)];
    for (let s = 0; s < steps; s++)
      spots.push([curve(before[0], a[0], b[0], behind[0], s / steps), a[1] + (nearTurn(b[1] - a[1]) * s) / steps]);
  }
  spots.push(closed ? spots[0]! : line.at(-1)!);
  const seen = spots.map(([along, around]) => sheet.seen(along, around));
  const lifts = seen.map(({ at, normal }) => {
    const reach = 0.04;
    const aside = unit(cross(normal, [0, 1, 0.01]));
    const hits = [-0.4, 0, 0.4].map(share =>
      over.hit(add(at, add(scale(normal, reach), scale(aside, share * wide))), scale(normal, -1), reach),
    );
    return Math.max(0, ...hits.map(hit => (hit ? reach - hit.far : 0)));
  });
  const highest = lifts.map((_, i) => Math.max(...lifts.slice(Math.max(0, i - 2), i + 3)));
  const middles = smoothed(
    seen.map(({ at, normal }, i) => add(at, scale(normal, highest[i]! + 0.0015))),
    closed,
  );

  let long = 0;
  const r = Math.min(thick * 0.5, wide * 0.2);
  // From one edge over the top to the other one, and back underneath.
  const profile: Vector2[] = [
    [-0.5, -0.002 / thick],
    [-0.5, 0.6],
    [-0.5 + r / wide, 1],
    [-0.25, 1],
    [0.25, 1],
    [0.5 - r / wide, 1],
    [0.5, 0.6],
    [0.5, -0.002 / thick],
  ];
  const lengths = middles.map((at, i) => (long += i === 0 ? 0 : length(subtract(at, middles[i - 1]!))));
  piece.net(middles.length, profile.length, false, (row, column) => {
    const next = middles[Math.min(row + 1, middles.length - 1)]!;
    const last = middles[Math.max(row - 1, 0)]!;
    const ahead =
      row === middles.length - 1 && closed
        ? subtract(middles[1]!, last)
        : row === 0 && closed
          ? subtract(next, middles.at(-2)!)
          : subtract(next, last);
    const { normal, holds } = seen[row]!;
    const aside = unit(cross(ahead, normal));
    const up = unit(cross(aside, ahead));
    const [across, high] = profile[column]!;
    const at = add(middles[row]!, add(scale(aside, -across * wide), scale(up, high * thick)));
    return { at, place: [across * wide, lengths[row]!], holds };
  });
}

/** The same place on a ring by the short way. */
function nearTurn(turn: number): number {
  return turn - Math.round(turn);
}

/** Through b and c, softly (Catmull and Rom, 1974). */
function curve(a: number, b: number, c: number, d: number, t: number): number {
  return b + 0.5 * t * (c - a + t * (2 * a - 5 * b + 4 * c - d + t * (3 * (b - c) + d - a)));
}

function smoothed(list: Vector3[], closed: boolean): Vector3[] {
  let out = list;
  for (let i = 0; i < 6; i++) {
    out = out.map((at, k) => {
      const isEnd = k === 0 || k === out.length - 1;
      if (isEnd && !closed) return at;
      const before = out[k === 0 ? out.length - 2 : k - 1]!;
      const behind = out[k === out.length - 1 ? 1 : k + 1]!;
      return add(scale(at, 0.5), scale(add(before, behind), 0.25));
    });
  }
  return out;
}

/** Which way something stands that lies on a sheet: to its right as one looks at it, up, and out of it. */
export interface Stand {
  at: Vector3;
  right: Vector3;
  up: Vector3;
  out: Vector3;
  holds: Holds;
}

export function standOn(sheet: Sheet, [along, around]: Spot, upright = false): Stand {
  const { at, normal, holds } = sheet.seen(along, around);
  const above = unit(subtract(sheet.seen(along - 0.02, around).at, sheet.seen(along + 0.02, around).at));
  const out = upright ? unit([normal[0], 0, normal[2]]) : normal;
  const up = unit(subtract(upright ? [0, 1, 0] : above, scale(out, dot(upright ? [0, 1, 0] : above, out))));
  return { at, right: cross(up, out), up, out, holds };
}

function from(stand: Stand, [x, y, z]: Vector3): Vector3 {
  return add(stand.at, add(scale(stand.right, x), add(scale(stand.up, y), scale(stand.out, z))));
}

/** The same, further out of the sheet, further up, and further to the right. */
export function moved(stand: Stand, out: number, up = 0, right = 0): Stand {
  return { ...stand, at: from(stand, [right, up, out]) };
}

/** A strap from one temple below the chin to the other. */
export function chinStrap(piece: Piece, body: Dressing, wide: number): void {
  const head = body.skin("head");
  const way = body.around(0.35);
  const middle = way.long / 2;
  const sheet = hung(way, head, {
    ...usual,
    from: middle - 0.03,
    to: middle + 0.03,
    gap: 0.001,
    around: () => 1,
    along: () => 1,
    spans: () => true,
    seconds: 0,
  });
  const line = [-0.36, -0.27, -0.18, -0.09, 0, 0.09, 0.18, 0.27, 0.36].map((around): Spot => [middle, around]);
  band(piece, sheet, head, line, wide, 0.002);
}

/** Something round, such as a flask or a hat. `outline` goes from the middle of its top to its edge, and may differ from side to side:
 * it gets an angle that is 0 below and half a turn above. */
export function turned(
  piece: Piece,
  stand: Stand,
  outline: Vector2[] | ((angle: number) => Vector2[]),
  sides = 16,
  stretch: Vector2 = [1, 1],
): void {
  const outlines = Array.from({ length: sides }, (_, side) =>
    typeof outline === "function" ? outline((side / sides) * 2 * Math.PI) : outline,
  );
  let long = 0;
  const first = outlines[0]!;
  const lengths = first.map((spot, i) => (long += i === 0 ? 0 : Math.hypot(spot[0] - first[i - 1]![0], spot[1] - first[i - 1]![1])));
  piece.net(first.length, sides + 1, true, (row, column) => {
    const angle = (column / sides) * 2 * Math.PI;
    const [far, high] = outlines[column % sides]![row]!;
    const at = from(stand, [Math.sin(angle) * far * stretch[0], -Math.cos(angle) * far * stretch[1], high]);
    return { at, place: [(column / sides) * 2 * Math.PI * Math.max(far, 0.02), lengths[row]!], holds: stand.holds };
  });
}

export function button(piece: Piece, stand: Stand, far: number, high: number): void {
  const outline: Vector2[] = [
    [0, high * 0.7],
    [far * 0.6, high * 0.7],
    [far * 0.75, high],
    [far * 0.95, high * 0.9],
    [far, high * 0.5],
    [far * 0.95, 0],
  ];
  turned(piece, stand, outline, 12);
}

/** A box with round edges that lies with its back on `stand`: a pouch, a buckle. */
export function box(piece: Piece, stand: Stand, size: Vector3, round: number, bulge = 0): void {
  const [wide, high, deep] = size;
  const quarter = [0, 0.4, 0.75, 1].map(t => (t * Math.PI) / 2);
  // How far in from the edge, and how deep, from the back over the rounded edge to the middle of the front.
  const rings: Vector2[] = [
    [0, 0],
    ...quarter.map((angle): Vector2 => [round * (1 - Math.cos(angle)), deep - round + round * Math.sin(angle)]),
  ];
  const inward = [0.06, 0.2, 0.4, 0.6, 0.8, 1];
  const outline = (inset: number): Vector2[] => {
    const [w, h] = [wide / 2 - inset, high / 2 - inset];
    const r = Math.max(1e-4, Math.min(round * 1.2 - inset, w, h));
    const corner = (x: number, y: number, begin: number) =>
      [0, 0.33, 0.67, 1].map((t): Vector2 => {
        const angle = begin + (t * Math.PI) / 2;
        return [x * (w - r) + Math.cos(angle) * r, y * (h - r) + Math.sin(angle) * r];
      });
    const corners = [corner(1, 1, 0), corner(-1, 1, Math.PI / 2), corner(-1, -1, Math.PI), corner(1, -1, 1.5 * Math.PI)];
    return corners.flatMap((points, i) => {
      const [end, next] = [points.at(-1)!, corners[(i + 1) % 4]![0]!];
      const between = [0.2, 0.4, 0.6, 0.8].map((t): Vector2 => [end[0] + (next[0] - end[0]) * t, end[1] + (next[1] - end[1]) * t]);
      return [...points, ...between];
    });
  };
  const all = [
    ...rings.map(([inset, depth]) => outline(inset).map(([x, y]): Vector3 => [x, y, depth])),
    ...inward.map(share =>
      outline(round).map(([x, y]): Vector3 => {
        const [aside, up] = [x * (1 - share), y * (1 - share)];
        return [aside, up, deep + bulge * (1 - (aside / (wide / 2 - round)) ** 2) * (1 - (up / (high / 2 - round)) ** 2)];
      }),
    ),
  ].toReversed();
  piece.net(all.length, all[0]!.length + 1, true, (row, column) => {
    const [x, y, z] = all[row]![column % all[0]!.length]!;
    return { at: from(stand, [x, y, z]), place: [x + z, y + z], holds: stand.holds };
  });
}

/** A collar that stands up around a neck and falls over. `open` is the part of a ring that is missing in front. */
export function collar(
  piece: Piece,
  sheet: Sheet,
  size: { stand: number; fall: number; points: number; open: number; along?: number },
): void {
  const thick = 0.004;
  const columns = 72;
  const along = size.along ?? sheet.from + sheet.cell;
  // Up on the inside, over the fold, down on the outside, and back up underneath: how far along the cloth, and on which side of it.
  const ups = [0, 0.35, 0.7, 0.92];
  const downs = [0.03, 0.12, 0.3, 0.55, 0.8, 0.97, 1];
  const profile = [
    ...downs.toReversed().map(share => ({ share, side: -1, falls: true })),
    ...downs.map(share => ({ share, side: 1, falls: true })),
  ];
  const inside = ups.map(share => ({ share, side: 1, falls: false }));
  const all = [...inside.map(part => ({ ...part, side: 0 })), ...profile.slice(downs.length), ...profile.slice(0, downs.length)];
  piece.net(all.length, columns + 1, false, (row, column) => {
    const turn = column / columns;
    const around = size.open + (1 - 2 * size.open) * turn;
    const { at, holds } = sheet.seen(along, around);
    const angle = around * 2 * Math.PI;
    const out: Vector3 = [Math.sin(angle), 0, Math.cos(angle)];
    const { share, side, falls } = all[row]!;
    const isEnd = Math.min(turn, 1 - turn);
    const long = size.fall + size.points * smooth(0.2, 0, isEnd) ** 2;
    const stand = size.stand * (0.55 + 0.45 * smooth(0, 0.25, isEnd));
    const top = add(at, add([0, stand, 0], scale(out, -0.1 * stand)));
    if (!falls) return { at: add(at, scale(subtract(top, at), share)), place: [turn * 0.42, share * stand], holds };
    // It bends over in a small circle, and then lies on the shoulders.
    const way = unit(add(scale(out, 0.75), [0, -1, 0]));
    const bend = 0.006;
    const down = add(top, add(scale(way, share * long), scale(out, bend * smooth(0, 0.12, share))));
    const outside = unit(add(scale(out, 1), [0, 0.75, 0]));
    const roof = add(down, scale(outside, side * thick * 0.5 * smooth(1.02, 0.9, share) + bend * smooth(0, 0.1, share) * 0.5));
    return { at: roof, place: [turn * 0.42, stand + share * long], holds };
  });
}

/** A shoe is higher than a foot, and everywhere as wide as what is above. */
function asSeenFromAbove(foot: Under, ground: number): Under {
  const heights = [0, 0.008, 0.016, 0.024, 0.034, 0.045];
  return {
    ...foot,
    hit(from, along, reach) {
      const height = from[1] - ground;
      const low = ground + height * (0.78 + 0.22 * smooth(0.06, 0.12, height));
      const seen = heights
        .filter(up => up === 0 || height + up < 0.05)
        .flatMap(up => foot.hit([from[0], Math.max(low, ground + 0.004) + up, from[2]], along, reach) ?? []);
      return seen.length > 0 ? seen.reduce((best, hit) => (hit.far < best.far ? hit : best)) : undefined;
    },
  };
}

/** Leather around what is on a foot and up the leg, and what it stands on. The body has to be `sole` above the ground. */
export function boot(
  on: Dressing,
  side: "left" | "right",
  leather: Stuff,
  rubber: Stuff,
  high: number,
  sole: number,
  over: Under = on.skin(`${side}Leg`),
): Piece[] {
  const ankle = on.joint(`${side}Foot`);
  const ball = on.joint(`${side}Toes`);
  const middle: Vector3 = [ankle[0], 0, ankle[2] * 0.35 + ball[2] * 0.65 - 0.035];
  const top: Vector3 = [ankle[0], high, ankle[2]];
  // Rings lie flat, so that a foot is one of them from heel to toe.
  const flat: Way = {
    long: high - sole,
    look(along, around) {
      const height = high - along;
      const share = smooth(sole + 0.09, sole + 0.03, height);
      const from: Vector3 = [top[0], height, top[2] + (middle[2] - top[2]) * share];
      return { from, way: [Math.sin(around * 2 * Math.PI), 0, Math.cos(around * 2 * Math.PI)] };
    },
    spot(at) {
      const { from } = this.look(high - at[1], 0);
      const [x, z] = [at[0] - from[0], at[2] - from[2]];
      const turn = Math.atan2(x, z) / (2 * Math.PI);
      return { along: high - at[1], around: turn < 0 ? turn + 1 : turn, far: Math.hypot(x, z) };
    },
  };
  const piece = on.start(leather);
  const cell = 0.0065;
  const sheet = cloth(
    piece,
    flat,
    asSeenFromAbove(over, sole),
    {
      from: 0,
      to: high - sole - 0.004,
      cell,
      gap: 0.005,
      around: () => 1,
      along: () => 1,
      spans: () => true,
      sewn: () => true,
      seconds: 0,
    },
    0.01,
  );

  const under = on.start(rubber);
  const wide = 0.004;
  // From the leather out, down, and in again under the foot, where both sides meet. The middle of the foot does not touch the ground.
  const outline: Vector2[] = [
    [-0.004, sole + 0.004],
    [wide, sole + 0.004],
    [wide + 0.001, sole],
    [wide, 0.002],
    [wide - 0.002, 0],
    [-0.02, 0],
    [-0.045, 0],
  ];
  const meets = outline.length - 1;
  const last = sheet.rows - 1;
  under.net(outline.length, sheet.columns + 1, true, (row, column) => {
    const index = sheet.at(last, column);
    const at = sheet.point(index);
    const { from } = flat.look(high - at[1], 0);
    const way = unit([at[0] - from[0], 0, at[2] - from[2]]);
    const [out, height] = outline[row]!;
    const arch = smooth(-0.05, -0.02, at[2] - middle[2]) * smooth(0.035, 0.0, at[2] - middle[2]) * 0.012;
    const place = add([at[0], Math.max(height, height < sole - 0.001 ? arch : 0), at[2]], scale(way, out));
    if (row === meets) place[0] = from[0];
    return { at: place, place: [(column / sheet.columns) * 0.6, height + out], holds: sheet.holds[index]! };
  });
  return [piece, under];
}

function fanned(polygon: number[]): number[] {
  return polygon.slice(2).flatMap((_, i) => [polygon[0]!, polygon[i + 1]!, polygon[i + 2]!]);
}
