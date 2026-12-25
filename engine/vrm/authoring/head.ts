// Puts a person together from a head that is given as many OBJ files. What comes out is a .vrm file like any other, with the shapes of
// the face under the names of ARKit, and with a tissue for each material that says what it is made of.
import { readdirSync } from "node:fs";
import { cross, subtract, unit, type Vector2, type Vector3 } from "../../scene/authoring/vectors.ts";
import { Glb } from "./glb.ts";
import { grownBrows, grownLashes, shuffled, type Strand } from "./strands.ts";
import { ball, halfBall, Rays } from "./rays.ts";
import { lookOf, middle, smooth, type Marks } from "./regions.ts";
import { readMoves, readShape, type Corner, type Shape } from "./shapes.ts";
import { bonesOf, holdsAt, type Bone } from "./skeleton.ts";

export type Tissue = "skin" | "gums" | "teeth" | "eye" | "tears" | "lids" | "hair";
type Span = readonly [first: number, last: number];

/** Where everything is in a folder with a head. */
export interface Kit {
  folder: string;
  rest: string;
  /** Nothing for a file that is no shape of a face. */
  shapeName(file: string): string | undefined;
  /** How much of some shapes a face has already while nothing happens in it. Heads are scanned with their eyes wide open. */
  relaxed: Record<string, number>;
  /** What makes one person's head different from another's, the strongest first. */
  people: string[];
  /** How many of its units one metre has. */
  metre: number;
  /** Where its middle is in somebody who stands on the ground, in metres. */
  origin: Vector3;
  parts: { tissue: Tissue; polygons: Span }[];
  /** Polygons that show where lashes go, from the lid to the tip. */
  lashes: Span;
  /** The points of each eyeball. */
  eyes: { left: Span; right: Span };
  /** The 68 marks of Multi-PIE. */
  landmarks: number[];
}

/** A point that goes along with others, each as far as its share says. */
export type Bound = { points: number[]; shares: number[] };

/** Moves smaller than this, in metres, are left out. */
const least = 2e-5;
const sky_rays = 160;

export function personOf(folder: string, kit: Kit): Uint8Array {
  const from = `${folder}/${kit.folder}`;
  const head = readShape(`${from}/${kit.rest}`);
  const inMetres = (moves: Float32Array) => moves.map(value => value / kit.metre);

  const names = readdirSync(from)
    .sort()
    .flatMap(file => (kit.shapeName(file) ? [{ file, name: kit.shapeName(file)! }] : []));
  const files = [...names.map(({ file }) => file), ...kit.people];
  const moves = files.map(file => inMetres(readMoves(`${from}/${file}`, head.points)));

  const rest = inMetres(head.points).map((value, i) => value + kit.origin[i % 3]!);
  names.forEach(({ name }, shape) => {
    const share = kit.relaxed[name.replace(/(Left|Right)$/, "")] ?? 0;
    if (share > 0) relax(rest, moves[shape]!, share);
  });

  const body = new Body(kit, head, rest);
  body.watchSky(moves[names.findIndex(({ name }) => name === "jawOpen")]!);
  return body.write(
    names.map(({ name }) => name),
    moves,
  );
}

/** From now on the face rests a little way along this move, and only the rest of the way is left. */
function relax(rest: Float32Array, move: Float32Array, share: number): void {
  for (let i = 0; i < rest.length; i++) {
    rest[i] += move[i]! * share;
    move[i] *= 1 - share;
  }
}

class Body {
  private readonly normals: Float32Array;
  private readonly bones: Bone[];
  private readonly marks: Marks;
  private readonly bound: Bound[] = [];
  private readonly positions: number[] = [];
  private readonly directions: number[] = [];
  private readonly places: number[] = [];
  private readonly looks: number[] = [];
  private readonly open: number[] = [];
  private readonly joints: number[] = [];
  private readonly holds: number[] = [];
  private readonly corners = new Map<Tissue, number[]>();
  /** The points that are moved by the kit itself. All later ones are hair. */
  private skinEnd = 0;

  constructor(
    private readonly kit: Kit,
    private readonly head: Shape,
    private readonly rest: Float32Array,
  ) {
    this.normals = normalsOf(rest, head.polygons);
    const eyes = [this.middleOfBall(kit.eyes.left), this.middleOfBall(kit.eyes.right)] as const;
    this.bones = bonesOf(...eyes);
    const placeOf = new Map(head.polygons.flat());
    this.marks = {
      at: kit.landmarks.map(index => this.at(index)),
      on: kit.landmarks.map(index => this.placeAt(placeOf.get(index)!)),
    };
    for (const { tissue, polygons } of kit.parts) this.addPart(tissue, polygons);
    this.skinEnd = this.bound.length;

    const rays = new Rays(rest, this.trianglesOf("skin"));
    const lashes = head.polygons.slice(kit.lashes[0], kit.lashes[1] + 1);
    const strands = [...grownBrows(this.marks, rest, this.trianglesOf("skin"), rays), ...grownLashes(lashes, head.places, rest, [...eyes])];
    for (const strand of shuffled(strands)) this.addStrand(strand);
  }

  /** How open the place around each point is, and to which side. What is inside a mouth is seen while it is open. */
  watchSky(jawOpen: Float32Array): void {
    const solid = this.trianglesOf("skin", "gums", "teeth", "eye");
    const closed = new Rays(this.rest, solid);
    const opened = this.rest.map((value, i) => value + jawOpen[i]!);
    const talking = new Rays(opened, solid);
    const isInMouth = new Set([...(this.corners.get("gums") ?? []), ...(this.corners.get("teeth") ?? [])]);

    for (let i = 0; i < this.bound.length; i++) {
      const isHair = i >= this.skinEnd;
      const direction = this.directions.slice(i * 3, i * 3 + 3) as Vector3;
      const position = this.positions.slice(i * 3, i * 3 + 3) as Vector3;
      const shift = isInMouth.has(i) ? this.moved(i, jawOpen) : ([0, 0, 0] as Vector3);
      const from = position.map((value, k) => value + shift[k]! + (isHair ? 0 : direction[k]! * 0.0004)) as Vector3;
      const rays = isInMouth.has(i) ? talking : closed;
      const free = (isHair ? ball(48) : halfBall(direction, sky_rays)).filter(way => !rays.hit(from, way, 0.4));
      const share = free.length / (isHair ? 48 : sky_rays);
      const side = free.length > 0 ? middle(free) : direction;
      this.open.push(
        ...unit(Math.hypot(...side) > 1e-6 ? side : [0, 1, 0]).map(value => Math.round((value * 0.5 + 0.5) * 255)),
        Math.round(share * 255),
      );
    }
  }

  write(names: string[], moves: Float32Array[]): Uint8Array {
    const glb = new Glb();
    const attributes = {
      POSITION: glb.list("VEC3", new Float32Array(this.positions)),
      NORMAL: glb.list("VEC3", new Float32Array(this.directions)),
      TEXCOORD_0: glb.list("VEC2", new Float32Array(this.places)),
      JOINTS_0: glb.list("VEC4", new Uint8Array(this.joints)),
      WEIGHTS_0: glb.list("VEC4", new Float32Array(this.holds)),
      _LOOK: glb.list("VEC4", new Uint8Array(this.looks), true),
      _OPEN: glb.list("VEC4", new Uint8Array(this.open), true),
    };
    const targets = moves.map(move => this.target(glb, move));
    const tissues = [...this.corners.keys()];
    const { bones } = this;
    const head = bones.length;
    const nodes = [
      ...bones.map(bone => ({
        name: bone.name,
        translation: subtract(bone.at, bone.parent ? bones[this.jointOf(bone.parent)]!.at : [0, 0, 0]),
        children: bones.flatMap((other, i) => (other.parent === bone.name ? [i] : [])),
      })),
      { name: "face", mesh: 0, skin: 0 },
    ].map(node => ("children" in node && node.children.length === 0 ? { ...node, children: undefined } : node));

    return glb.done({
      scenes: [{ nodes: [0, head] }],
      nodes,
      skins: [{ joints: bones.map((_, i) => i), inverseBindMatrices: this.inverses(glb) }],
      meshes: [
        {
          primitives: tissues.map((tissue, material) => ({
            attributes,
            indices: glb.list("SCALAR", new Uint32Array(this.corners.get(tissue)!)),
            material,
            targets,
          })),
          extensions: { KENGI_people: { first: names.length, count: moves.length - names.length } },
        },
      ],
      materials: tissues.map(tissue => ({ name: tissue, doubleSided: tissue === "hair", extensions: { KENGI_tissue: { tissue } } })),
      extensionsUsed: ["VRMC_vrm", "KENGI_tissue", "KENGI_people"],
      extensions: {
        VRMC_vrm: {
          specVersion: "1.0",
          humanoid: { humanBones: Object.fromEntries(bones.map(({ name }, node) => [name, { node }])) },
          lookAt: { type: "bone", ...eyesTurnFreely },
          expressions: {
            custom: Object.fromEntries(names.map((name, index) => [name, { morphTargetBinds: [{ node: head, index, weight: 1 }] }])),
          },
        },
      },
    });
  }

  private addPart(tissue: Tissue, [first, last]: Span): void {
    const corners = this.corners.get(tissue) ?? [];
    this.corners.set(tissue, corners);
    const known = new Map<string, number>();
    for (const polygon of this.head.polygons.slice(first, last + 1)) {
      const points = polygon.map(corner => {
        const name = corner.join();
        if (!known.has(name)) known.set(name, this.addPoint(tissue, corner));
        return known.get(name)!;
      });
      for (let i = 2; i < points.length; i++) corners.push(points[0]!, points[i - 1]!, points[i]!);
    }
  }

  private addPoint(tissue: Tissue, [point, place]: Corner): number {
    const at = this.at(point);
    const on = this.placeAt(place);
    const eye = this.eyeOf(point);
    this.positions.push(...at);
    this.directions.push(...this.normals.subarray(point * 3, point * 3 + 3));
    this.places.push(...(eye ? eye.seen(at) : on));
    this.hold(eye ? { [eye.name]: 1 } : holdsAt(at));

    // Only the face has marks around it, and pictures of other parts begin at 1.
    const look = tissue === "skin" && on[0] <= 1 ? lookOf(at, on, this.marks) : { lips: 0, blood: 0.3, dark: 0, oil: 0 };
    this.looks.push(...[look.lips, look.blood, look.dark, look.oil].map(value => Math.round(value * 255)));
    return this.bound.push({ points: [point], shares: [1] }) - 1;
  }

  /** Two points beside each other for each place along it. The shader pulls them apart. */
  private addStrand({ points, width, random, darkness, bound }: Strand): void {
    const corners = this.corners.get("hair") ?? [];
    this.corners.set("hair", corners);
    points.forEach((at, i) => {
      const before = points[Math.max(i - 1, 0)]!;
      const behind = points[Math.min(i + 1, points.length - 1)]!;
      const along = i / (points.length - 1);
      const first = this.bound.length;
      for (const side of [-1, 1]) {
        this.positions.push(...at);
        this.directions.push(...unit(subtract(behind, before)));
        this.places.push(side * width * 0.5, along);
        this.looks.push(Math.round(random * 255), Math.round(darkness * 255), 0, 0);
        this.hold(holdsAt(points[0]!));
        this.bound.push(bound[i]!);
      }
      if (i > 0) corners.push(first - 2, first - 1, first, first - 1, first + 1, first);
    });
  }

  private hold(holds: Record<string, number>): void {
    const all = Object.entries(holds)
      .filter(([, share]) => share > 0)
      .slice(0, 4);
    for (let i = 0; i < 4; i++) {
      this.joints.push(all[i] ? this.jointOf(all[i]![0]) : 0);
      this.holds.push(all[i]?.[1] ?? 0);
    }
  }

  private target(glb: Glb, moves: Float32Array): { POSITION?: number; NORMAL?: number } {
    const normals = normalsOf(
      this.rest.map((value, i) => value + moves[i]!),
      this.head.polygons,
    ).map((value, i) => value - this.normals[i]!);
    const positions = new Float32Array(this.bound.length * 3);
    const turns = new Float32Array(this.bound.length * 3);
    for (let i = 0; i < this.bound.length; i++) {
      const move = this.moved(i, moves);
      positions.set(move, i * 3);
      if (i < this.skinEnd && Math.hypot(...move) >= least) turns.set(this.moved(i, normals), i * 3);
    }
    return { POSITION: glb.moves(positions, least), NORMAL: glb.moves(turns, 1e-3) };
  }

  private moved(index: number, moves: Float32Array): Vector3 {
    const { points, shares } = this.bound[index]!;
    return [0, 1, 2].map(k => points.reduce((sum, point, i) => sum + moves[point * 3 + k]! * shares[i]!, 0)) as Vector3;
  }

  private inverses(glb: Glb): number {
    return glb.list(
      "MAT4",
      new Float32Array(this.bones.flatMap(({ at: [x, y, z] }) => [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, -x, -y, -z, 1])),
    );
  }

  private jointOf(name: string): number {
    return this.bones.findIndex(bone => bone.name === name);
  }

  /** Corners as the kit counts its points. */
  private trianglesOf(...tissues: Tissue[]): Uint32Array {
    return Uint32Array.from(tissues.flatMap(tissue => this.corners.get(tissue) ?? []).map(index => this.bound[index]!.points[0]!));
  }

  private at(point: number): Vector3 {
    return [...this.rest.subarray(point * 3, point * 3 + 3)] as Vector3;
  }

  private placeAt(place: number): Vector2 {
    return [...this.head.places.subarray(place * 2, place * 2 + 2)] as Vector2;
  }

  /** The cornea stands out in front, so only the other sides say where the middle of an eyeball is. */
  private middleOfBall([first, last]: Span): Vector3 {
    const points = Array.from({ length: last - first + 1 }, (_, i) => this.at(first + i));
    const low = [0, 1, 2].map(k => Math.min(...points.map(point => point[k]!))) as Vector3;
    const high = [0, 1, 2].map(k => Math.max(...points.map(point => point[k]!))) as Vector3;
    return [(low[0] + high[0]) / 2, (low[1] + high[1]) / 2, low[2] + (high[0] - low[0]) / 2];
  }

  private eyeOf(point: number): Eye | undefined {
    const side = (["left", "right"] as const).find(side => point >= this.kit.eyes[side][0] && point <= this.kit.eyes[side][1]);
    return side && new Eye(`${side}Eye`, this.bones[this.jointOf(`${side}Eye`)]!.at);
  }
}

class Eye {
  constructor(
    readonly name: string,
    private readonly middle: Vector3,
  ) {}

  /** Seen from in front, where the edge of the eyeball is 1. */
  seen(at: Vector3): Vector2 {
    const [x, y, z] = unit(subtract(at, this.middle));
    // Whatever is behind the middle must not look like a second iris.
    const aside = Math.hypot(x, y) || 1;
    const away = z >= 0 ? 1 : (2 - aside) / aside;
    return [x * away, y * away];
  }
}

/** What VRM calls the range of an eye: it turns as far as it is told. */
const eyesTurnFreely = Object.fromEntries(
  ["rangeMapHorizontalInner", "rangeMapHorizontalOuter", "rangeMapVerticalDown", "rangeMapVerticalUp"].map(name => [
    name,
    { inputMaxValue: 40, outputScale: 40 },
  ]),
);

/** For each point, the mean of the polygons around it, each as much as its angle there. */
function normalsOf(points: Float32Array, polygons: Corner[][]): Float32Array {
  const sums = new Float32Array(points.length);
  const at = (point: number) => [points[point * 3]!, points[point * 3 + 1]!, points[point * 3 + 2]!] as Vector3;
  for (const polygon of polygons) {
    polygon.forEach(([point], i) => {
      const here = at(point);
      const ahead = subtract(at(polygon[(i + 1) % polygon.length]![0]), here);
      const back = subtract(at(polygon[(i + polygon.length - 1) % polygon.length]![0]), here);
      const normal = cross(ahead, back);
      const size = Math.hypot(...normal);
      if (size < 1e-14) return;
      const angle = Math.atan2(size, ahead[0] * back[0] + ahead[1] * back[1] + ahead[2] * back[2]);
      for (let k = 0; k < 3; k++) sums[point * 3 + k]! += (normal[k]! / size) * angle;
    });
  }
  for (let i = 0; i < sums.length; i += 3) {
    const size = Math.hypot(sums[i]!, sums[i + 1]!, sums[i + 2]!) || 1;
    for (let k = 0; k < 3; k++) sums[i + k]! /= size;
  }
  return sums;
}
