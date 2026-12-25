// Builds maps from code: every shape is drawn, stops movement and rays, and catches light.
import { corner, repeatingUv } from "./corner.ts";
import { Pack } from "./pack.ts";
import { add, cross, dot, scale, subtract, unit, type Vector2, type Vector3 } from "./vectors.ts";

/** `kind` is one of `Surface` in engine/shaders/layout.zig, or a scanned material. */
export interface Look {
  kind: string | Scan;
  tint: Vector3;
  /** What it is made of: one of `Stuff` in engine/physics/physics.zig. */
  stuff: string;
}

/** Returns the number of its material. */
export function addLook(pack: Pack, { kind, tint }: Look): number {
  return pack.add("material", { tint, kind: typeof kind === "string" ? kind : pack.scan(kind.name, kind.wide, kind.colors) });
}

export interface Scan {
  name: string;
  wide: number;
  colors: "dyed" | "matched";
}

export function look(kind: string, red: number, green: number, blue: number): Look {
  return { kind, tint: [red, green, blue], stuff: STUFF[kind] ?? "unknown" };
}

/** Pictures of something real, in a folder of that name, which show `wide` metres from left to right. With a colour, that is what all of
 * it together looks like from far away. What is painted over scans needs corners of its own: see `Pack.scan`. */
export function scanned(name: string, wide: number, stuff: string, color?: Vector3): Look {
  return { kind: { name, wide, colors: color ? "matched" : "dyed" }, tint: color ?? [1, 1, 1], stuff };
}

/** A door, window or arch. `at` is its middle, measured from the start of the wall. Heights are measured from the foot of the wall. */
export interface Opening {
  at: number;
  width: number;
  bottom?: number;
  top: number;
  arch?: boolean;
}

interface Wall {
  from: Vector2;
  direction: Vector2;
  thickness: number;
  look: Look;
}

/** These pictures show one whole thing, so they are stretched over a side. */
const FITTED = ["framed", "boards"];
const FITTED_UVS: Vector2[] = [
  [0, 0],
  [0, 1],
  [1, 1],
  [1, 0],
];

/** What surfaces are made of. One of `Stuff` in engine/physics/physics.zig. */
export const STUFF: Record<string, string> = {
  plaster: "stone",
  brick: "stone",
  concrete: "stone",
  tiles: "stone",
  rock: "stone",
  planks: "wood",
  framed: "wood",
  boards: "wood",
  bark: "wood",
  metal: "metal",
  ribbed: "metal",
  netting: "metal",
  steel: "metal",
  gravel: "earth",
  soil: "earth",
  sand: "sand",
  grass: "grass",
  leaves: "leaves",
  glass: "glass",
  water: "water",
};

const ARCH_PIECES = 8;

export class Level {
  private pack = new Pack();
  /** The corners of the triangles for each look, so that each is drawn in one go. */
  private groups = new Map<string, { look: Look; indices: number[] }>();

  /** A shape without dents, from its flat sides. The order of the corners does not matter. */
  shape(sides: Vector3[][], look: Look, walkThrough = false): void {
    const points = sides.flat();
    const middle = [0, 1, 2].map(axis => points.reduce((sum, point) => sum + point[axis]!, 0) / points.length) as Vector3;

    const firstFace = this.pack.count("faces");
    for (const corners of sides) this.side(corners, middle, look);
    if (walkThrough) return;

    const low = [0, 1, 2].map(axis => Math.min(...points.map(point => point[axis]!)));
    const high = [0, 1, 2].map(axis => Math.max(...points.map(point => point[axis]!)));
    this.pack.add("solids", { low, high, first: firstFace, planes: { count: sides.length, lets_rays_through: false }, stuff: look.stuff });
  }

  /** A flat outline of x and z, pushed from height `low` to `high`. */
  column(outline: Vector2[], low: number, high: number, look: Look, walkThrough = false): void {
    const outlineAt = (y: number) => outline.map(([x, z]): Vector3 => [x, y, z]);
    this.shape(sidesBetween(outlineAt(low), outlineAt(high)), look, walkThrough);
  }

  /** From one corner to the opposite one. */
  block(from: Vector3, to: Vector3, look: Look, walkThrough = false): void {
    const outline = rectangle(Math.min(from[0], to[0]), Math.min(from[2], to[2]), Math.max(from[0], to[0]), Math.max(from[2], to[2]));
    this.column(outline, Math.min(from[1], to[1]), Math.max(from[1], to[1]), look, walkThrough);
  }

  /** Standing on `foot`, turned by `yaw`. */
  box(foot: Vector3, size: Vector3, look: Look, yaw = 0): void {
    const [sine, cosine] = [Math.sin(yaw), Math.cos(yaw)];
    const [halfWidth, halfDepth] = [size[0] / 2, size[2] / 2];
    const outline = rectangle(-halfWidth, -halfDepth, halfWidth, halfDepth).map(
      ([x, z]): Vector2 => [foot[0] + cosine * x + sine * z, foot[2] - sine * x + cosine * z],
    );
    this.column(outline, foot[1], foot[1] + size[1], look);
  }

  round(foot: Vector3, radius: number, height: number, look: Look, sides = 12): void {
    const outline = Array.from({ length: sides }, (_, i): Vector2 => {
      const angle = (i / sides) * 2 * Math.PI;
      return [foot[0] + Math.cos(angle) * radius, foot[2] + Math.sin(angle) * radius];
    });
    this.column(outline, foot[1], foot[1] + height, look);
  }

  /** A straight beam between two points. */
  beam(from: Vector3, to: Vector3, thickness: number, look: Look): void {
    const along = unit(subtract(to, from));
    const side = unit(cross(along, Math.abs(along[1]) > 0.9 ? [1, 0, 0] : [0, 1, 0]));
    const up = cross(side, along);

    const outlineAt = (end: Vector3) =>
      rectangle(-1, -1, 1, 1).map(
        ([sideways, upwards]) =>
          end.map((value, axis) => value + ((side[axis]! * sideways + up[axis]! * upwards) * thickness) / 2) as Vector3,
      );
    this.shape(sidesBetween(outlineAt(from), outlineAt(to)), look);
  }

  /** Something round, as if made on a lathe. `profile` says how far along and how thick it is there, from one end to the other, and may
   * come back inside of it. It is round to the eye, and nobody bumps into it. */
  turned(begin: Vector3, along: Vector3, profile: Vector2[], look: Look, sides = 16): void {
    const side = unit(cross(along, Math.abs(along[1]) > 0.9 ? [1, 0, 0] : [0, 1, 0]));
    const up = cross(side, along);
    const indices = this.indicesOf(look);

    for (let i = 1; i < profile.length; i++) {
      const [start, end] = [profile[i - 1]!, profile[i]!];
      const slope = Math.hypot(end[0] - start[0], end[1] - start[1]);
      const [outwards, onwards] = [(end[0] - start[0]) / slope, (start[1] - end[1]) / slope];
      const first = this.pack.count("vertices");

      for (let turn = 0; turn <= sides; turn++) {
        const angle = (turn / sides) * 2 * Math.PI;
        const out = add(scale(side, Math.cos(angle)), scale(up, Math.sin(angle)));
        const normal = add(scale(out, outwards), scale(along, onwards));

        for (const [far, radius] of [start, end]) {
          const position = add(begin, add(scale(along, far), scale(out, radius)));
          this.pack.add("vertices", corner(position, normal, [angle * radius, far]));
        }
        if (turn < sides) {
          const near = first + turn * 2;
          indices.push(near, near + 1, near + 3, near, near + 3, near + 2);
        }
      }
    }
  }

  /** Steps from `foot`, going up along x or z. `run` is how far each step goes, and its sign is the direction. */
  stairs(foot: Vector3, along: "x" | "z", width: number, steps: number, rise: number, run: number, look: Look): void {
    const [x, y, z] = foot;
    for (let i = 0; i < steps; i++) {
      const start = i * run;
      const end = (i + 1) * run;
      const top = y + (i + 1) * rise;
      const bottom = Math.max(y, top - rise * 2.2);

      if (along === "x") this.block([x + start, bottom, z - width / 2], [x + end, top, z + width / 2], look);
      else this.block([x - width / 2, bottom, z + start], [x + width / 2, top, z + end], look);
    }
  }

  /** A wall from one place on the ground to another, given as x and z, with doors, windows and arches in it. */
  wall(from: Vector2, to: Vector2, low: number, high: number, thickness: number, look: Look, openings: Opening[] = []): void {
    const length = Math.hypot(to[0] - from[0], to[1] - from[1]);
    const wall: Wall = { from, direction: [(to[0] - from[0]) / length, (to[1] - from[1]) / length], thickness, look };

    let built = 0;
    for (const opening of [...openings].sort((a, b) => a.at - b.at)) {
      const [start, end] = [opening.at - opening.width / 2, opening.at + opening.width / 2];
      if (start < built - 1e-6 || end > length + 1e-6) throw new Error(`the opening at ${opening.at} does not fit`);

      this.wallRectangle(wall, built, start, low, high);
      this.wallRectangle(wall, start, end, low, low + (opening.bottom ?? 0));
      if (opening.arch) this.wallAboveArch(wall, opening, low + opening.top, high);
      else this.wallRectangle(wall, start, end, low + opening.top, high);
      built = end;
    }
    this.wallRectangle(wall, built, length, low, high);
  }

  /** Somewhere the game can find again by its name. */
  place(name: string, position: Vector3, yaw: number): void {
    this.pack.add("places", { position, yaw, pitch: 0, name });
  }

  /** `color` is the light that falls on a wall one metre away. */
  lamp(position: Vector3, reach: number, color: Vector3 = [6, 4.32, 2.52]): void {
    this.pack.add("lamps", { position, reach, color, ahead: [0, -1, 0], narrow: -1 });
  }

  async write(path: string): Promise<void> {
    const { pack } = this;
    for (const { look, indices } of this.groups.values()) {
      const first = pack.count("indices");
      for (const index of indices) pack.add("indices", index);
      pack.add("parts", { first, count: indices.length, material: addLook(pack, look) });
    }

    const size = await pack.write(path);
    const triangles = pack.count("indices") / 3;
    console.log(
      `${path}: ${triangles} triangles, ${pack.count("solids")} solid parts, ${pack.count("material")} materials, ${pack.count("places")} places, ${(size / 1024).toFixed(0)} KB`,
    );
  }

  /** One flat side of a shape around `middle`: its triangles, and the plane that everything solid is behind. */
  private side(corners: Vector3[], middle: Vector3, look: Look): void {
    let normal = unit(cross(subtract(corners[1]!, corners[0]!), subtract(corners[2]!, corners[0]!)));
    let ordered = corners;
    const facesInwards = dot(normal, subtract(corners[0]!, middle)) < 0;
    if (facesInwards) {
      normal = normal.map(value => -value) as Vector3;
      ordered = corners.toReversed();
    }

    const start = this.pack.count("vertices");
    const fitted = typeof look.kind === "string" && FITTED.includes(look.kind) && ordered.length === 4;
    ordered.forEach((position, i) => {
      this.pack.add("vertices", corner(position, normal, fitted ? FITTED_UVS[i]! : repeatingUv(position, normal)));
    });

    const indices = this.indicesOf(look);
    for (let i = 2; i < ordered.length; i++) indices.push(start, start + i - 1, start + i);

    this.pack.add("faces", { normal, far: dot(normal, ordered[0]!) });
  }

  private indicesOf(look: Look): number[] {
    const key = JSON.stringify(look);
    if (!this.groups.has(key)) this.groups.set(key, { look, indices: [] });
    return this.groups.get(key)!.indices;
  }

  /** The outline goes along the wall and up. */
  private wallPiece({ from, direction, thickness, look }: Wall, outline: Vector2[]): void {
    const outlineAt = (offset: number) =>
      outline.map(
        ([along, y]): Vector3 => [
          from[0] + direction[0] * along - direction[1] * offset,
          y,
          from[1] + direction[1] * along + direction[0] * offset,
        ],
      );
    this.shape(sidesBetween(outlineAt(-thickness / 2), outlineAt(thickness / 2)), look);
  }

  /** Nothing when there is no room for it. */
  private wallRectangle(wall: Wall, start: number, end: number, low: number, high: number): void {
    if (end - start > 1e-3 && high - low > 1e-3) this.wallPiece(wall, rectangle(start, low, end, high));
  }

  private wallAboveArch(wall: Wall, { at, width }: Opening, top: number, high: number): void {
    const radius = width / 2;
    const center = top - radius;
    const archPoint = (i: number): Vector2 => {
      const angle = (i / ARCH_PIECES) * Math.PI;
      return [at - Math.cos(angle) * radius, center + Math.sin(angle) * radius];
    };

    for (let i = 0; i < ARCH_PIECES; i++) {
      const [start, end] = [archPoint(i), archPoint(i + 1)];
      this.wallPiece(wall, [start, end, [end[0], high], [start[0], high]]);
    }
  }
}

function rectangle(left: number, low: number, right: number, high: number): Vector2[] {
  return [
    [left, low],
    [right, low],
    [right, high],
    [left, high],
  ];
}

/** All sides of the shape between two outlines that have the same number of corners. */
function sidesBetween(first: Vector3[], second: Vector3[]): Vector3[][] {
  const around = first.map((_, i) => {
    const next = (i + 1) % first.length;
    return [first[i]!, first[next]!, second[next]!, second[i]!];
  });
  return [first, second, ...around];
}
