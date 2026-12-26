// Puts a person together from a body and a head that is given as many OBJ files. What comes out is a .vrm file like any other, with the
// shapes of the face under the names of ARKit, and with a tissue for each material that says what it is made of.
import { readdirSync } from "node:fs";
import { add, cross, scale, subtract, unit, type Vector2, type Vector3 } from "../../scene/authoring/vectors.ts";
import { raised, sewn, type Holds, type Naked, type Sewn } from "./body.ts";
import { Dressing, insideOf, joined, skinOf, wornBy, type Outfit, type Piece, type Somebody, type Stuff } from "./clothes.ts";
import { faceMap } from "./face-map.ts";
import { isSeen } from "./hidden.ts";
import { type Tissue } from "./tissues.ts";
import { Glb } from "./glb.ts";
import { croppedHair, hairiness, grownBrows, grownLashes, shuffled, type Strand } from "./strands.ts";
import { ball, halfBall, Rays } from "./rays.ts";
import { lookOf, middle, smooth, type Marks } from "./regions.ts";
import { readMoves, readShape, type Corner } from "./shapes.ts";
import { inverseOf, skeletonOf, type Bone } from "./skeleton.ts";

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
const cloth_rays = 48;

export function personOf(folder: string, kit: Kit, standing: Naked, outfit?: Outfit): Uint8Array {
  const naked = outfit ? raised(standing, outfit.raised) : standing;
  const from = `${folder}/${kit.folder}`;
  const head = readShape(`${from}/${kit.rest}`);
  const inMetres = (moves: Float32Array) => moves.map(value => value / kit.metre);

  const names = readdirSync(from)
    .sort()
    .flatMap(file => (kit.shapeName(file) ? [{ file, name: kit.shapeName(file)! }] : []));
  const read = (file: string) => inMetres(readMoves(`${from}/${file}`, head.points));
  const people = outfit?.people ?? [];
  const known = kit.people.slice(0, Math.max(0, ...people.map(({ mix }) => mix.length))).map(read);
  const moves = [...names.map(({ file }) => read(file)), ...people.map(({ mix }) => mixed(known, mix, kit))];

  const rest = inMetres(head.points);
  names.forEach(({ name }, shape) => {
    const share = kit.relaxed[name.replace(/(Left|Right)$/, "")] ?? 0;
    if (share > 0) relax(rest, moves[shape]!, share);
  });

  putOver(rest, kit, naked);
  const isSkin = (polygon: number) =>
    kit.parts.some(({ tissue, polygons: [first, last] }) => tissue === "skin" && polygon >= first && polygon <= last);
  const whole = sewn({ points: rest, places: head.places, head: head.polygons, faces: moves }, isSkin, naked);

  const face = whole.head.filter((_, polygon) => isSkin(polygon));
  const dressing = new Dressing(naked, skinOf(whole.points, face));
  outfit?.dress(dressing);

  const body = new Body(kit, { ...whole, body: seenUnder(dressing.pieces, whole) }, naked, dressing.pieces);
  body.watchSky(whole.faces[names.findIndex(({ name }) => name === "jawOpen")]!);
  return body.write(
    names.map(({ name }) => name),
    whole,
    people,
  );
}

/** Skin that nobody can see is left out, so that it never comes through what covers it. */
function seenUnder(pieces: Piece[], whole: Sewn): Corner[][] {
  if (pieces.length === 0) return whole.body;
  const thickest = 0.09;
  // Toes may stick out of a shoe a little, and are covered all the same.
  const sticksOut = 0.012;
  const over = wornBy(pieces);
  const isInside = insideOf(pieces);
  const clothes = new Rays(...joined(pieces));
  const normals = normalsOf(whole.points, whole.body);
  const isCovered = new Map<number, boolean>();
  for (const [point] of whole.body.flat()) {
    if (isCovered.has(point)) continue;
    const at = [...whole.points.subarray(point * 3, point * 3 + 3)] as Vector3;
    const way = [...normals.subarray(point * 3, point * 3 + 3)] as Vector3;
    // Out from the skin another layer may be nearer than the inside of this one, and back to it another sleeve, as in the bend of an elbow.
    const isBelow = [-sticksOut, 0].some(from => isInside(add(at, scale(way, from)), way, thickest));
    const isBehind = [0.01, 0.03, thickest].some(from => over.hit(add(at, scale(way, from)), scale(way, -1), from + sticksOut));
    isCovered.set(point, isBelow || isBehind || !isSeen(at, clothes));
  }
  // Into an opening one can look a little way, the more so when a hand bends.
  const open = new Set(whole.body.flatMap(polygon => polygon.map(([point]) => point)).filter(point => !isCovered.get(point)));
  for (let ring = 0; ring < 5; ring++) {
    const beside = whole.body.filter(polygon => polygon.some(([point]) => open.has(point)));
    for (const [point] of beside.flat()) open.add(point);
  }
  return whole.body.filter(polygon => polygon.some(([point]) => open.has(point)));
}

/** Brings the head to where the body has its eyes. */
function putOver(rest: Float32Array, kit: Kit, { eyes }: Naked): void {
  const balls = [kit.eyes.left, kit.eyes.right].map(span => middleOfBall(rest, span));
  const shift = subtract(middle([eyes.left, eyes.right]), middle(balls));
  for (let i = 0; i < rest.length; i++) rest[i]! += shift[i % 3]!;
}

/** The way to somebody else's face. The eyes stay where they are, so that everybody sees from the same place. */
function mixed(people: Float32Array[], shares: number[], { eyes }: Kit): Float32Array {
  const out = new Float32Array(people[0]!.length);
  shares.forEach((share, person) => out.forEach((_, i) => (out[i]! += people[person]![i]! * share)));
  const points = [eyes.left, eyes.right].flatMap(([first, last]) => Array.from({ length: last - first + 1 }, (_, i) => first + i));
  const shift = middle(points.map(point => [...out.subarray(point * 3, point * 3 + 3)] as Vector3));
  return out.map((value, i) => value - shift[i % 3]!);
}

/** From now on the face rests a little way along this move, and only the rest of the way is left. */
function relax(rest: Float32Array, move: Float32Array, share: number): void {
  for (let i = 0; i < rest.length; i++) {
    rest[i] += move[i]! * share;
    move[i] *= 1 - share;
  }
}

class Body {
  private readonly rest: Float32Array;
  private readonly polygons: Corner[][];
  private readonly headAt: Vector3;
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
  private readonly clothes: { stuff: Stuff; corners: number[] }[] = [];
  /** The points that are moved by the kit itself. Then comes hair, and all later ones are clothes. */
  private skinEnd = 0;
  private hairEnd = 0;

  constructor(
    private readonly kit: Kit,
    private readonly whole: Sewn,
    naked: Naked,
    pieces: Piece[],
  ) {
    const rest = whole.points;
    this.rest = rest;
    this.polygons = [...whole.head, ...whole.body];
    this.normals = normalsOf(rest, this.polygons);
    const eyes = { left: middleOfBall(rest, kit.eyes.left), right: middleOfBall(rest, kit.eyes.right) };
    this.bones = skeletonOf(naked.joints, eyes);
    this.headAt = naked.joints.get("head")!;
    const placeOf = new Map(whole.head.flat());
    this.marks = {
      at: kit.landmarks.map(index => this.at(index)),
      on: kit.landmarks.map(index => this.placeAt(placeOf.get(index)!)),
    };
    for (const { tissue, polygons } of kit.parts) this.addPart(tissue, whole.head.slice(polygons[0], polygons[1] + 1));
    this.addPart("skin", whole.body);
    this.skinEnd = this.bound.length;

    const rays = new Rays(rest, this.trianglesOf("skin"));
    const lashes = whole.head.slice(kit.lashes[0], kit.lashes[1] + 1);
    const over = wornBy(pieces);
    const isSeen = (at: Vector3, normal: Vector3) => !over.hit(add(at, scale(normal, 0.05)), scale(normal, -1), 0.05);
    const strands = [
      ...croppedHair(this.marks, rest, this.trianglesOf("skin"), isSeen),
      ...grownBrows(this.marks, rest, this.trianglesOf("skin"), rays),
      ...grownLashes(lashes, whole.places, rest, [eyes.left, eyes.right]),
    ];
    for (const strand of shuffled(strands)) this.addStrand(strand);
    this.hairEnd = this.bound.length;
    for (const piece of pieces) this.addPiece(piece);
  }

  /** How open the place around each point is, and to which side. What is inside a mouth is seen while it is open. */
  watchSky(jawOpen: Float32Array): void {
    const solid = Uint32Array.from([
      ...(["skin", "gums", "teeth", "eye"] as const).flatMap(tissue => this.corners.get(tissue) ?? []),
      ...this.clothes.flatMap(({ corners }) => corners),
    ]);
    const resting = Float32Array.from(this.positions);
    const closed = new Rays(resting, solid);
    const jaw = this.bound.flatMap((_, i) => this.moved(i, jawOpen));
    const talking = new Rays(
      resting.map((value, i) => value + jaw[i]!),
      solid,
    );
    const isInMouth = new Set([...(this.corners.get("gums") ?? []), ...(this.corners.get("teeth") ?? [])]);

    for (let i = 0; i < this.bound.length; i++) {
      const isHair = i >= this.skinEnd && i < this.hairEnd;
      const count = isHair ? 48 : i >= this.hairEnd ? cloth_rays : sky_rays;
      const direction = this.directions.slice(i * 3, i * 3 + 3) as Vector3;
      const position = this.positions.slice(i * 3, i * 3 + 3) as Vector3;
      const shift = isInMouth.has(i) ? this.moved(i, jawOpen) : ([0, 0, 0] as Vector3);
      const from = position.map((value, k) => value + shift[k]! + (isHair ? 0 : direction[k]! * 0.0004)) as Vector3;
      const rays = isInMouth.has(i) ? talking : closed;
      const free = (isHair ? ball(count) : halfBall(direction, count)).filter(way => !rays.hit(from, way, 0.4));
      const share = free.length / count;
      const side = free.length > 0 ? middle(free) : direction;
      this.open.push(
        ...unit(Math.hypot(...side) > 1e-6 ? side : [0, 1, 0]).map(value => Math.round((value * 0.5 + 0.5) * 255)),
        Math.round(share * 255),
      );
    }
    this.brightenBuried();
  }

  /** Nobody sees what lies under something else, so it takes after its neighbours. Its darkness would else shine through to them. */
  private brightenBuried(): void {
    const buried = 0.06 * 255;
    const beside = new Map<number, Set<number>>();
    for (const { corners } of this.clothes) {
      for (let i = 0; i < corners.length; i++) {
        const [point, next] = [corners[i]!, corners[i % 3 === 2 ? i - 2 : i + 1]!];
        if (this.open[point * 4 + 3]! < buried) beside.set(point, (beside.get(point) ?? new Set()).add(next));
        if (this.open[next * 4 + 3]! < buried) beside.set(next, (beside.get(next) ?? new Set()).add(point));
      }
    }
    for (let round = 0; round < 4; round++) {
      const found = [...beside].flatMap(([point, others]) => {
        const seen = [...others].map(other => this.open[other * 4 + 3]!).filter(share => share >= buried);
        return seen.length > 0 ? [[point, Math.round(seen.reduce((sum, share) => sum + share, 0) / seen.length)] as const] : [];
      });
      for (const [point, share] of found) {
        this.open[point * 4 + 3] = share;
        beside.delete(point);
      }
    }
  }

  /** The first shapes are faces, and then come other people. */
  write(names: string[], { faces }: Sewn, people: Somebody[]): Uint8Array {
    const glb = new Glb();
    const attributes = {
      POSITION: glb.list("VEC3", new Float32Array(this.positions)),
      NORMAL: glb.list("VEC3", new Float32Array(this.directions)),
      TEXCOORD_0: glb.list("VEC2", new Float32Array(this.places)),
      JOINTS_0: glb.list("VEC4", new Uint8Array(this.joints)),
      WEIGHTS_0: glb.list("VEC4", new Uint8Array(this.holds), true),
      _LOOK: glb.list("VEC4", new Uint8Array(this.looks), true),
      _OPEN: glb.list("VEC4", new Uint8Array(this.open), true),
    };
    const targets = faces.map(move => this.target(glb, move));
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
          primitives: [...this.corners.values(), ...this.clothes.map(({ corners }) => corners)].map((corners, material) => ({
            attributes,
            indices: glb.list("SCALAR", new Uint32Array(corners)),
            material,
            targets,
          })),
        },
      ],
      materials: [
        ...tissues.map(tissue => ({
          name: tissue,
          doubleSided: tissue === "hair",
          extensions: { KENGI_tissue: { tissue, map: tissue === "skin" ? { index: 0 } : undefined } },
        })),
        ...this.clothes.map(({ stuff }) => ({
          name: stuff.scan?.name ?? stuff.surface,
          doubleSided: true,
          extensions: { KENGI_tissue: { tissue: "cloth", ...stuff } },
        })),
      ],
      images: [glb.picture(faceMap(this.marks))],
      textures: [{ source: 0 }],
      extensionsRequired: ["KHR_mesh_quantization"],
      extensionsUsed: ["KHR_mesh_quantization", "VRMC_vrm", "KENGI_tissue", "KENGI_people"],
      extensions: {
        KENGI_people: { people: people.map(({ features }, i) => ({ node: head, index: names.length + i, features })) },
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

  private addPart(tissue: Tissue, polygons: Corner[][]): void {
    const corners = this.corners.get(tissue) ?? [];
    this.corners.set(tissue, corners);
    const known = new Map<string, number>();
    for (const polygon of polygons) {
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
    this.hold(eye ? { [eye.name]: 1 } : this.holdsAt(at, point));

    // Only the face has marks around it, and pictures of other parts begin at 1.
    const look = tissue === "skin" && on[0] <= 1 ? lookOf(at, on, this.marks) : { lips: 0, blood: 0, dark: 0, oil: 0 };
    // Cropped hair leaves its shade on the skin.
    if (tissue === "skin") look.dark = Math.max(look.dark, 0.9 * hairiness(at, this.marks));
    this.looks.push(...[look.lips, look.blood, look.dark, look.oil].map(value => Math.round(value * 255)));
    return this.bound.push({ points: [point], shares: [1] }) - 1;
  }

  private addPiece({ stuff, points, normals, places, holds, corners }: Piece): void {
    const first = this.bound.length;
    // One by one, because so many are too much for one call.
    for (const value of points) this.positions.push(value);
    for (const value of normals) this.directions.push(value);
    for (const value of places) this.places.push(value);
    for (const hold of holds) {
      this.hold(hold);
      this.looks.push(0, 0, 0, 0);
      this.bound.push({ points: [], shares: [] });
    }
    this.clothes.push({ stuff, corners: corners.map(corner => corner + first) });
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
        this.hold({ head: 1 });
        this.bound.push(bound[i]!);
      }
      if (i > 0) corners.push(first - 2, first - 1, first, first - 1, first + 1, first);
    });
  }

  /** The chin belongs to the head, however low it is, and the nape to the neck. */
  private holdsAt(at: Vector3, point: number): Holds {
    const [, y, z] = subtract(at, this.headAt);
    const byHead = smooth(-0.094, -0.009, y + 0.55 * z);
    const others = this.whole.holds[point] ?? { neck: 1 };
    const out: Holds = { head: byHead };
    for (const [name, share] of Object.entries(others)) out[name] = (out[name] ?? 0) + share * (1 - byHead);
    return out;
  }

  private hold(holds: Holds): void {
    const all = Object.entries(holds)
      .filter(([, share]) => share > 0)
      .sort(([, a], [, b]) => b - a)
      .slice(0, 4);
    const sum = all.reduce((sum, [, share]) => sum + share, 0);
    const steps = [0, 1, 2, 3].map(i => Math.round(((all[i]?.[1] ?? 0) / sum) * 255));
    // Together they always hold it whole.
    steps[0]! += 255 - steps.reduce((sum, step) => sum + step, 0);
    this.holds.push(...steps);
    for (let i = 0; i < 4; i++) this.joints.push(all[i] ? this.jointOf(all[i]![0]) : 0);
  }

  private target(glb: Glb, moves: Float32Array): { POSITION?: number; NORMAL?: number } {
    const normals = normalsOf(
      this.rest.map((value, i) => value + moves[i]!),
      this.polygons,
    ).map((value, i) => value - this.normals[i]!);
    const positions = new Float32Array(this.bound.length * 3);
    const turns = new Float32Array(this.bound.length * 3);
    for (let i = 0; i < this.bound.length; i++) {
      const move = this.moved(i, moves);
      positions.set(move, i * 3);
      if (i < this.skinEnd && Math.hypot(...move) >= least) turns.set(this.moved(i, normals), i * 3);
    }
    return { POSITION: glb.moves(positions, least, Int16Array), NORMAL: glb.moves(turns, 0.004, Int8Array) };
  }

  private moved(index: number, moves: Float32Array): Vector3 {
    const { points, shares } = this.bound[index]!;
    return [0, 1, 2].map(k => points.reduce((sum, point, i) => sum + moves[point * 3 + k]! * shares[i]!, 0)) as Vector3;
  }

  private inverses(glb: Glb): number {
    return glb.list("MAT4", new Float32Array(this.bones.flatMap(inverseOf)));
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
    return [...this.whole.places.subarray(place * 2, place * 2 + 2)] as Vector2;
  }

  private eyeOf(point: number): Eye | undefined {
    const side = (["left", "right"] as const).find(side => point >= this.kit.eyes[side][0] && point <= this.kit.eyes[side][1]);
    return side && new Eye(`${side}Eye`, this.bones[this.jointOf(`${side}Eye`)]!.at);
  }
}

/** The cornea stands out in front, so only the other sides say where the middle of an eyeball is. */
function middleOfBall(rest: Float32Array, [first, last]: Span): Vector3 {
  const points = Array.from({ length: last - first + 1 }, (_, i) => rest.subarray((first + i) * 3, (first + i) * 3 + 3));
  const low = [0, 1, 2].map(k => Math.min(...points.map(point => point[k]!))) as Vector3;
  const high = [0, 1, 2].map(k => Math.max(...points.map(point => point[k]!))) as Vector3;
  return [(low[0] + high[0]) / 2, (low[1] + high[1]) / 2, low[2] + (high[0] - low[0]) / 2];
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
