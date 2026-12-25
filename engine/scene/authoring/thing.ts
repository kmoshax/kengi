// Things of boards, bands and turned parts, with edges that catch light. Metres, with up at +y, right at +x and ahead toward -z.
import { add, cross, dot, length, scale, subtract, unit, type Vector2, type Vector3 } from "./vectors.ts";
import type { Look } from "./shapes.ts";

/** Where a part is, and which way it looks. The three ways are at right angles. */
export interface Frame {
  at: Vector3;
  right: Vector3;
  up: Vector3;
  ahead: Vector3;
}

/** A flat side. Its `uv` count metres, and grain runs along the second of them. It is dyed with `dye`, from 0 to 1. */
export interface Face {
  points: Vector3[];
  uv: Vector2[];
  dye?: number;
}

export interface Corner {
  position: Vector3;
  normal: Vector3;
  uv: Vector2;
  dye: number;
}

/** Whatever of a thing has the same look. */
export interface Part {
  look: Look;
  corners: Corner[];
  indices: number[];
}

interface Draft extends Part {
  /** The number of each corner by all that it is. */
  known: Map<string, number>;
}

interface Board {
  wide: number;
  thick: number;
  long: number;
}

interface Cut {
  /** How much of each edge is taken off. */
  bevel?: number;
  dye?: number;
  /** Nobody sees what is below it. */
  lies?: boolean;
  /** How thick and wide its end ahead is, compared with the other one. */
  taper?: number;
}

/** Edges are worn, so they are brighter than the rest. */
const WORN = 1.3;
/** Sides that meet at less than this angle look as if they were one round side. */
const ROUND = Math.cos((50 * Math.PI) / 180);

export const UPRIGHT: Frame = { at: [0, 0, 0], right: [1, 0, 0], up: [0, 1, 0], ahead: [0, 0, -1] };

export class Thing {
  private byLook = new Map<Look, Draft>();
  private next: number;

  /** Things with different seeds are of the same kind, but no two boards of them are alike. */
  constructor(seed = 1) {
    this.next = seed * 0x9e3779b1;
  }

  get parts(): Part[] {
    return [...this.byLook.values()];
  }

  /** Anything between two numbers. */
  between(low: number, high: number): number {
    this.next = (this.next + 0x6d2b79f5) | 0;
    let mixed = Math.imul(this.next ^ (this.next >>> 15), this.next | 1);
    mixed ^= mixed + Math.imul(mixed ^ (mixed >>> 7), mixed | 61);
    return low + (high - low) * (((mixed ^ (mixed >>> 14)) >>> 0) / 2 ** 32);
  }

  /** With its middle in the frame, `wide` to the right, `thick` upward and `long` ahead, which is where the grain runs. */
  board({ wide, thick, long }: Board, frame: Frame, look: Look, { bevel = 0.003, dye = 1, lies = false, taper = 1 }: Cut = {}): void {
    const half: Vector3 = [wide / 2, thick / 2, long / 2];
    const moved: Vector2 = [this.between(0, 5), this.between(0, 5)];
    const faces: Face[] = [];
    const tapered = ([x, y, z]: Vector3): Vector3 => {
      const by = 1 + (taper - 1) * (0.5 + z / long);
      return [x * by, y * by, z];
    };

    for (const signs of SIGNS) {
      const flat = signs.filter(sign => sign === 0).length;
      const points = cornersOf(signs).map(of => of.map((sign, axis) => sign * (half[axis]! - (signs[axis] === 0 ? bevel : 0))) as Vector3);
      const shown = flat === 2 ? points : points.map((point, i) => bevelled(point, i, signs, half, bevel));
      if (lies && signs[1] === -1) continue;
      faces.push({
        points: outward(shown).map(point => placed(frame, tapered(point))),
        uv: outward(shown).map(point => alongBoard(point, signs, moved)),
        dye: flat === 2 ? dye : Math.min(1, dye * WORN),
      });
    }
    this.add(faces, look);
  }

  /** Lines of points beside each other, joined to a sheet. Whoever sees its front has the lines go to the right and the points up. */
  sheet(lines: Vector3[][], look: Look, uvAt: (line: number, point: number) => Vector2, dye = 1): void {
    const faces: Face[] = [];
    for (let line = 0; line + 1 < lines.length; line++) {
      for (let point = 0; point + 1 < lines[line]!.length; point++) {
        const corners = [
          [line, point],
          [line + 1, point],
          [line + 1, point + 1],
          [line, point + 1],
        ] as const;
        faces.push({ points: corners.map(([a, b]) => lines[a]![b]!), uv: corners.map(([a, b]) => uvAt(a, b)), dye });
      }
    }
    this.add(faces, look);
  }

  /** What a lathe makes of an outline: how far from the axis, and how far ahead. The outline goes ahead along the outside. */
  turned(outline: Vector2[], frame: Frame, look: Look, { around = 24, dye = 1 } = {}): void {
    const lines = Array.from({ length: around + 1 }, (_, step) => {
      const angle = (-2 * Math.PI * (step % around)) / around;
      return outline.map(([far, ahead]) => placed(frame, [far * Math.cos(angle), far * Math.sin(angle), ahead]));
    });
    const widest = Math.max(...outline.map(([far]) => far));
    this.sheet(lines, look, (line, point) => [(line / around) * 2 * Math.PI * widest, outline[point]![1]], dye);
  }

  /** Round and flat, seen from ahead, and cut out of a board: its grain runs upward. */
  disc(radius: number, frame: Frame, look: Look, { around = 24, dye = 1 } = {}): void {
    const moved: Vector2 = [this.between(0, 5), this.between(0, 5)];
    const edge = Array.from({ length: around }, (_, step): Vector2 => {
      const angle = (-2 * Math.PI * step) / around;
      return [radius * Math.cos(angle), radius * Math.sin(angle)];
    });
    const points = edge.map(([x, y]) => placed(frame, [x, y, 0]));
    this.add([{ points, uv: edge.map(([x, y]): Vector2 => [moved[0] + x, moved[1] + y]), dye }], look);
  }

  /** Round and as thick everywhere, along these places. Where the last is the first it closes. */
  rod(places: Vector3[], radius: number, look: Look, around = 8): void {
    const isClosed = nameOf(places[0]!) === nameOf(places.at(-1)!);
    const at = (i: number) => (isClosed ? places.at(i % (places.length - 1))! : places[Math.min(Math.max(i, 0), places.length - 1)]!);
    let up: Vector3 | undefined;
    const rings = places.map((place, i) => {
      const along = unit(subtract(at(i + 1), at(i === 0 && isClosed ? places.length - 2 : i - 1)));
      // Each ring is turned as little as possible against the one before.
      const wanted: Vector3 = up ?? (Math.abs(along[1]) < 0.9 ? [0, 1, 0] : [1, 0, 0]);
      up = unit(subtract(wanted, scale(along, dot(wanted, along))));
      const right = cross(along, up);
      return Array.from({ length: around + 1 }, (_, step) => {
        const angle = (2 * Math.PI * (step % around)) / around;
        return add(place, add(scale(right, radius * Math.cos(angle)), scale(up!, radius * Math.sin(angle))));
      });
    });
    let far = 0;
    const fars = places.map((place, i) => (far += i > 0 ? length(subtract(place, places[i - 1]!)) : 0));
    this.sheet(rings, look, (ring, step) => [(step / around) * 2 * Math.PI * radius, fars[ring]!]);
  }

  /** Sides that nearly go on in the same way are shaded as one, and large ones say more about how than small ones. */
  add(faces: Face[], look: Look): void {
    const part = this.partOf(look);
    const ways = faces.map(({ points }) => wayOf(points));
    const around = new Map<string, Vector3[]>();
    faces.forEach(({ points }, i) => points.forEach(point => listAt(around, nameOf(point)).push(ways[i]!)));

    faces.forEach(({ points, uv, dye = 1 }, i) => {
      const way = ways[i]!;
      if (dot(way, way) === 0) return;
      const own = unit(way);
      const numbers = points.map((position, k) => {
        const alike = around.get(nameOf(position))!.filter(other => dot(other, other) > 0 && dot(unit(other), own) > ROUND);
        return numberOf(part, { position, normal: unit(alike.reduce(add)), uv: uv[k]!, dye });
      });
      for (let k = 2; k < points.length; k++) part.indices.push(numbers[0]!, numbers[k - 1]!, numbers[k]!);
    });
  }

  /** Makes all that is there so far as much darker as it says for each place. */
  darken(shareAt: (position: Vector3) => number): void {
    for (const { corners } of this.byLook.values()) for (const corner of corners) corner.dye *= shareAt(corner.position);
  }

  /** All of another one, which stands upright in this frame. */
  take(other: Thing, frame: Frame = UPRIGHT): void {
    const way = { ...frame, at: [0, 0, 0] as Vector3 };
    const turned = (of: Frame, [x, y, z]: Vector3) => placed(of, [x, y, -z]);

    for (const { look, corners, indices } of other.parts) {
      const part = this.partOf(look);
      const numbers = corners.map(corner =>
        numberOf(part, { ...corner, position: turned(frame, corner.position), normal: turned(way, corner.normal) }),
      );
      part.indices.push(...indices.map(index => numbers[index]!));
    }
  }

  /** All that is there so far. */
  move(by: Vector3): void {
    for (const { corners } of this.byLook.values()) for (const corner of corners) corner.position = add(corner.position, by);
  }

  private partOf(look: Look): Draft {
    const known = this.byLook.get(look);
    if (known) return known;
    const part: Draft = { look, corners: [], indices: [], known: new Map() };
    this.byLook.set(look, part);
    return part;
  }
}

/** Corners that are alike in everything are one. */
function numberOf({ corners, known }: Draft, corner: Corner): number {
  const name = [nameOf(corner.position), nameOf(corner.normal), ...corner.uv.map(value => value.toFixed(4)), corner.dye.toFixed(3)].join(
    " ",
  );
  if (!known.has(name)) known.set(name, corners.push(corner) - 1);
  return known.get(name)!;
}

/** A place that is given to the right, up and ahead in a frame. */
export function placed({ at, right, up, ahead }: Frame, [x, y, z]: Vector3): Vector3 {
  return add(at, add(add(scale(right, x), scale(up, y)), scale(ahead, z)));
}

/** Turned in a frame around the way that it looks ahead, to the left by an angle. */
export function rolled(frame: Frame, angle: number): Frame {
  const [sine, cosine] = [Math.sin(angle), Math.cos(angle)];
  const right = add(scale(frame.right, cosine), scale(frame.up, sine));
  return { ...frame, right, up: cross(scale(frame.ahead, -1), right) };
}

/** Lies with its upper side toward `up`, and its long side toward `ahead`. */
export function lying(at: Vector3, up: Vector3, ahead: Vector3): Frame {
  return { at, right: cross(ahead, up), up, ahead };
}

/** One frame in another. */
export function within(outer: Frame, inner: Frame): Frame {
  // Ways are given as they are in the world, where ahead is toward -z.
  const turned = ([x, y, z]: Vector3) => add(add(scale(outer.right, x), scale(outer.up, y)), scale(outer.ahead, -z));
  return { at: add(outer.at, turned(inner.at)), right: turned(inner.right), up: turned(inner.up), ahead: turned(inner.ahead) };
}

/** The six sides, twelve edges and eight corners of a box, each by the way it looks. */
const SIGNS: Vector3[] = [-1, 0, 1]
  .flatMap(x => [-1, 0, 1].flatMap(y => [-1, 0, 1].map(z => [x, y, z] as Vector3)))
  .filter(signs => signs.some(sign => sign !== 0));

/** Which corners of the box a side has all of, an edge is between, or a corner is. */
function cornersOf(signs: Vector3): Vector3[] {
  const fixed = signs.filter(sign => sign !== 0).length;
  if (fixed === 3) return [signs, signs, signs];
  const free = [0, 1, 2].filter(axis => signs[axis] === 0);
  const ends =
    fixed === 1
      ? [
          [-1, -1],
          [1, -1],
          [1, 1],
          [-1, 1],
        ]
      : [[-1], [-1], [1], [1]];
  return ends.map(end => signs.map((sign, axis) => (sign !== 0 ? sign : end[free.indexOf(axis)]!)) as Vector3);
}

/** A point of a bevel is on the border of one of the sides that it joins. */
function bevelled(point: Vector3, i: number, signs: Vector3, half: Vector3, bevel: number): Vector3 {
  const fixed = [0, 1, 2].filter(axis => signs[axis] !== 0);
  const side = fixed.length === 3 ? fixed[i]! : fixed[[0, 1, 1, 0][i]!]!;
  return point.map((value, axis) => (fixed.includes(axis) && axis !== side ? signs[axis]! * (half[axis]! - bevel) : value)) as Vector3;
}

/** In the order in which they are seen from outside of something around zero. */
function outward(points: Vector3[]): Vector3[] {
  // The third number goes ahead and not back, so what is right in the world is wrong here.
  return dot(wayOf(points), points.reduce(add)) > 0 ? [...points].reverse() : points;
}

function alongBoard([x, y, z]: Vector3, signs: Vector3, [across, along]: Vector2): Vector2 {
  const isEnd = signs[0] === 0 && signs[1] === 0;
  if (isEnd) return [across + x, along + y * 0.2];
  return [across + (signs[1] === 0 ? y : x), along + z];
}

/** At right angles to a flat side, and as long as twice its size. */
function wayOf(points: Vector3[]): Vector3 {
  const [first, ...others] = points as [Vector3, ...Vector3[]];
  let way: Vector3 = [0, 0, 0];
  for (let i = 1; i < others.length; i++) way = add(way, cross(subtract(others[i - 1]!, first), subtract(others[i]!, first)));
  return way;
}

function nameOf(point: Vector3): string {
  return point.map(value => Math.round(value * 1e5)).join(" ");
}

function listAt<Item>(lists: Map<string, Item[]>, name: string): Item[] {
  if (!lists.has(name)) lists.set(name, []);
  return lists.get(name)!;
}
