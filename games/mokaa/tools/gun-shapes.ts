#!/usr/bin/env bun
// Writes the guns of the original game as plain triangles for gun-pictures.py and gun-things.ts, each marked as wood or steel:
//   bun games/mokaa/tools/gun-shapes.ts <game folder> <out.json>
// Which one it is says the colour of the original picture there. Nothing else of that picture is kept.
import { $ } from "bun";
import type { Point } from "./cells.ts";
import { Packs } from "./packs.ts";
import { shapeOf, type Quaternion, type Shape } from "./shape.ts";

interface Picture {
  width: number;
  height: number;
  pixels: Uint8Array;
}

/** What moves while somebody shoots and loads. Rounds are only seen while they go in. */
type Piece = "body" | "bolt" | "pump" | "magazine" | "rounds";

interface Gun {
  points: number[][];
  /** Three points each, and whether they are wood. */
  triangles: { corners: number[]; isWood: boolean; piece: Piece }[];
}

/** Where the picture does not tell the grips from the steel, they are all that is behind and below these places. Both are parts of the
 * length, counted from the back and from the top. */
interface Grip {
  ahead: number;
  below: number;
}

interface Source {
  model: string;
  picture: string;
  grip?: Grip;
  /** The surfaces and bones of the original that are something else than the body. */
  pieces?: Record<string, Piece>;
  /** Surfaces with a picture of their own, which have no wood on them. */
  steel?: string[];
  /** How its bones are turned, where the original only has that packed. */
  turn?: Quaternion;
}

/** By their names in games/mokaa/gun/gun.kf. */
const GUNS: Record<string, Source> = {
  garand: { model: "m1_garand", picture: "m1garand/garand", pieces: { gun3: "bolt", material8: "rounds" } },
  thompson: { model: "thompsonsmg", picture: "thompsonsmg/thompsonsmg", pieces: { clip: "magazine" } },
  bar: { model: "bar", picture: "bar/bar", pieces: { bolt: "bolt", bar4: "magazine" } },
  colt: { model: "colt45", picture: "colt45/colt45", pieces: { chamber: "bolt", clip: "magazine" } },
  kar98: { model: "kar98", picture: "kar98/kar98", pieces: { chamber: "bolt", material7: "rounds", material8: "rounds" } },
  mp40: { model: "mp40", picture: "mp40/mp40", pieces: { clip: "magazine" } },
  mp44: { model: "mp44", picture: "mp44/mp44", pieces: { cock: "bolt", mp44clip: "magazine" } },
  springfield: { model: "springfield", picture: "springfield/springfield", pieces: { object02: "bolt" }, steel: ["lens"] },
  kar98sniper: { model: "kar98sniper", picture: "kar98/kar98", pieces: { chamber: "bolt" }, steel: ["scope", "lens"] },
  shotgun: { model: "shotgun", picture: "winchester/winchester", pieces: { object01: "pump" }, turn: [0, Math.SQRT1_2, 0, -Math.SQRT1_2] },
  p38: { model: "p38", picture: "p38/p38", grip: { ahead: 0.33, below: 0.17 }, pieces: { clip: "magazine" } },
};

/** Wood has this much more red than blue. */
const WOODEN = 1.3;
/** How often every triangle asks those beside it. */
const ROUNDS = 6;

const [game, output] = process.argv.slice(2);
if (!game || !output) {
  console.error("bun games/mokaa/tools/gun-shapes.ts <game folder> <out.json>");
  process.exit(2);
}

const packs = await Packs.open(game);
const guns: Record<string, Gun> = {};
for (const [name, { model, picture, grip, pieces, steel, turn }] of Object.entries(GUNS)) {
  const shape = await shapeOf(packs, `models/weapons/${model}.tik`, turn);
  if (!shape) throw new Error(`the original game has no ${model}`);

  guns[name] = gunOf(shape, await readPicture(`textures/models/weapons/${picture}.tga`), pieces ?? {}, steel ?? [], grip);
  const wooden = guns[name].triangles.filter(triangle => triangle.isWood).length;
  console.log(`${name}: ${guns[name].triangles.length} triangles, ${wooden} of them wood`);
}
await Bun.write(output, JSON.stringify(guns));

function gunOf(shape: Shape, picture: Picture, pieces: Record<string, Piece>, steel: string[], grip?: Grip): Gun {
  const gun: Gun = { points: [], triangles: [] };
  for (const { name, points, bones, indices } of shape.surfaces) {
    const first = gun.points.length;
    gun.points.push(...points.map(point => [...point.position]));
    for (let i = 0; i < indices.length; i += 3) {
      const corners = indices.slice(i, i + 3);
      gun.triangles.push({
        corners: corners.map(corner => first + corner),
        isWood:
          !steel.includes(name) &&
          isWood(
            corners.map(corner => points[corner]!),
            picture,
          ),
        piece: pieces[name] ?? pieces[bones[corners[0]!]!.toLowerCase()] ?? "body",
      });
    }
  }
  for (let round = 0; round < ROUNDS; round++) agree(gun);
  if (grip) for (const triangle of gun.triangles) triangle.isWood = triangle.piece === "body" && isIn(grip, gun, triangle.corners);
  for (const triangle of gun.triangles) if (triangle.piece !== "body") triangle.isWood = triangle.piece === "pump";
  return gun;
}

/** Down is +z in the original. */
function isIn(grip: Grip, gun: Gun, corners: number[]): boolean {
  const [ahead, , down] = [0, 1, 2].map(axis => gun.points.map(point => point[axis]!)) as [number[], number[], number[]];
  const back = Math.min(...ahead);
  const top = Math.min(...down);
  const long = Math.max(...ahead) - back;
  return corners.every(corner => ahead[corner]! < back + grip.ahead * long && down[corner]! > top + grip.below * long);
}

/** One triangle of steel in the middle of wood is a scratch in the picture and no steel. */
function agree(gun: Gun): void {
  const sides = new Map<string, number[]>();
  const sidesOf = ({ corners }: Gun["triangles"][number]) => {
    const places = corners.map(corner => gun.points[corner]!.map(part => part.toFixed(2)).join());
    return places.map((place, i) => [place, places[(i + 1) % 3]!].sort().join(" "));
  };
  gun.triangles.forEach((triangle, i) => sidesOf(triangle).forEach(side => sides.set(side, [...(sides.get(side) ?? []), i])));

  const others = gun.triangles.map((triangle, i) => {
    const beside = new Set(sidesOf(triangle).flatMap(side => sides.get(side)!));
    beside.delete(i);
    const wooden = [...beside].filter(other => gun.triangles[other]!.isWood).length;
    return { wooden, all: beside.size };
  });
  others.forEach(({ wooden, all }, i) => {
    if (wooden * 2 !== all) gun.triangles[i]!.isWood = wooden * 2 > all;
  });
}

/** Asks in the middle of the triangle and near its corners. */
function isWood(corners: Point[], picture: Picture): boolean {
  const asked = [
    [1, 1, 1],
    [4, 1, 1],
    [1, 4, 1],
    [1, 1, 4],
  ];
  let [red, blue] = [1, 1];
  for (const weights of asked) {
    const whole = weights.reduce((sum, weight) => sum + weight);
    const [u, v] = [0, 1].map(axis => weights.reduce((sum, weight, i) => sum + corners[i]!.uv[axis]! * weight, 0) / whole);
    const at = (wrapped(v!, picture.height) * picture.width + wrapped(u!, picture.width)) * 3;
    red += picture.pixels[at]!;
    blue += picture.pixels[at + 2]!;
  }
  return red / blue > WOODEN;
}

function wrapped(place: number, size: number): number {
  return Math.min(size - 1, Math.floor((place - Math.floor(place)) * size));
}

async function readPicture(name: string): Promise<Picture> {
  const bytes = Buffer.from(await packs.bytes(name));
  const [width, height] = (await $`magick tga:- -format "%w %h" info: < ${bytes}`.text()).split(" ").map(Number) as [number, number];
  return { width, height, pixels: new Uint8Array(await $`magick tga:- -auto-orient -depth 8 rgb:- < ${bytes}`.arrayBuffer()) };
}
