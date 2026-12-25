#!/usr/bin/env bun
// Writes each gun as a .kengi shape that the game can hold:
//   bun games/mokaa/tools/gun-things.ts <guns.json of gun-shapes.ts> <out folder>
// Metres, with up at +y, right at +x and the muzzle toward -z. Zero is the end of the stock, or the back of a pistol, at the height of the
// barrel. They are made from files of the original game, so they stay in local/.
import { $ } from "bun";
import { tmpdir } from "node:os";
import { corner } from "../../../engine/scene/authoring/corner.ts";
import { Pack } from "../../../engine/scene/authoring/pack.ts";
import type { Vector2, Vector3 } from "../../../engine/scene/authoring/vectors.ts";

interface Triangle {
  /** Place and normal of each corner, as Blender has them: ahead, left, up. */
  corners: number[][];
  isWood: boolean;
}

const STEEL = [0.09, 0.092, 0.097] as const;
/** The scan of the wood is a deep red with hardly any green and blue in it. This makes it brown. */
const WALNUT = [0.08, 0.14, 0.07] as const;
const BRASS = [0.62, 0.42, 0.16] as const;
/** The grips of the P38 are of dark plastic. */
const DARK = [0.022, 0.015, 0.012] as const;

/** Millimetres from the axis of the barrel to the right and up, and from the back of the gun ahead. */
type Place = readonly [number, number, number];
interface Sights {
  /** A line through both is where the eye looks along. */
  rear: Place;
  front: Place;
  boxes?: { low: Place; high: Place }[];
  /** A hole to look through, with this radius, in a ring around `rear`. */
  hole?: number;
  /** What the original has between these places is in the way. */
  without?: { low: Place; high: Place };
}

/** Nobody looked along the sights of the original, so many have no post there and no notch. Those are our own. */
const SIGHTS: Record<string, Sights> = {
  garand: {
    rear: [0, 32, 346],
    front: [0, 30.5, 1068],
    hole: 3.2,
    boxes: [post(30.5, 6, 1068)],
    without: { low: [-6, 26.9, 300], high: [6, 40, 400] },
  },
  thompson: { rear: [0, 23.5, 283], front: [0, 23.4, 803], hole: 3.5, without: { low: [-8, 17.5, 200], high: [8, 40, 330] } },
  bar: { rear: [0, 30, 345], front: [0, 39.7, 1100], hole: 4.5 },
  colt: { rear: [0, 14.2, 40], front: [0, 15, 205], boxes: notch(14.2, 9, 40, 4) },
  kar98: { rear: [0, 16.5, 500], front: [0, 16.5, 1080], boxes: [post(16.5, 6, 1080), ...notch(16.5, 6, 500, 7)] },
  mp40: { rear: [0, 29.2, 412], front: [0, 30.5, 806], boxes: [post(30.5, 23, 806)] },
  mp44: { rear: [-3.8, 71, 500], front: [-4, 56.7, 923], boxes: notch(71, 60, 500, 9, -3.8) },
  p38: { rear: [0, 11, 22], front: [0, 13.3, 208] },
};

function post(top: number, foot: number, ahead: number) {
  return { low: [-1, foot, ahead - 2] as Place, high: [1, top, ahead + 2] as Place };
}

/** A plate that is `half` as wide to either side, with a gap in the middle. The gap ends a little below the line of sight. */
function notch(line: number, foot: number, ahead: number, half: number, middle = 0) {
  const [gap, deep, thick] = [half * 0.22, 1.8, 1.2];
  return [
    { low: [middle - half, foot, ahead - thick] as Place, high: [middle + half, line - deep, ahead + thick] as Place },
    { low: [middle - half, line - deep, ahead - thick] as Place, high: [middle - gap, line + 0.4, ahead + thick] as Place },
    { low: [middle + gap, line - deep, ahead - thick] as Place, high: [middle + half, line + 0.4, ahead + thick] as Place },
  ];
}

const [shapes, output] = process.argv.slice(2);
if (!shapes || !output) {
  console.error("bun games/mokaa/tools/gun-things.ts <guns.json> <out folder>");
  process.exit(2);
}

const triangles = `${tmpdir()}/kengi-guns-${process.pid}.json`;
await $`blender -b --python-exit-code 1 -P ${import.meta.dir}/gun-things.py -- ${shapes} ${triangles}`.quiet();
const guns: Record<string, { body: Triangle[] } & Record<string, Triangle[]>> = await Bun.file(triangles).json();
await Bun.file(triangles).delete();
for (const [name, pieces] of Object.entries(guns)) {
  const zero = zeroOf(pieces.body);
  for (const [piece, all] of Object.entries(pieces)) await write(name, piece, all, zero);
}

/** Where the barrel is and the gun ends, as Blender has them: ahead, left, up. */
function zeroOf(body: Triangle[]): Vector3 {
  const places = body.flatMap(triangle => triangle.corners);
  const back = Math.min(...places.map(([ahead]) => ahead!));
  const front = Math.max(...places.map(([ahead]) => ahead!));
  const muzzle = places.filter(([ahead]) => ahead! > front - 0.002);
  return [back, middleOf(muzzle.map(place => place[1]!)), middleOf(muzzle.map(place => place[2]!))];
}

/** Each piece has the zero of the whole gun, so that it is in its place where the gun is. */
async function write(name: string, piece: string, triangles: Triangle[], [back, left, up]: Vector3): Promise<void> {
  const sights = piece === "body" ? SIGHTS[name] : undefined;
  const pack = new Pack();
  const wood = triangles.some(triangle => triangle.isWood) ? pack.scan("wood_table_001", 0.5, "matched") : undefined;
  const reach = { low: [Infinity, Infinity, Infinity], high: [-Infinity, -Infinity, -Infinity] };
  for (const isWood of [false, true]) {
    const first = pack.count("indices");
    for (const triangle of triangles.filter(one => one.isWood === isWood)) {
      const corners = (triangle.corners as [number, number, number, number, number, number][]).map(
        ([x, y, z, normalX, normalY, normalZ]) => ({
          place: [left - y, z - up, back - x] as Vector3,
          normal: [-normalY, normalZ, -normalX] as Vector3,
        }),
      );
      if (sights?.without && corners.every(({ place }) => isWithin(sights.without!, place))) continue;
      for (const { place, normal } of corners) {
        addCorner(pack, place, normal);
        [place[0], place[1], -place[2]].forEach((part, axis) => {
          reach.low[axis] = Math.min(reach.low[axis]!, part);
          reach.high[axis] = Math.max(reach.high[axis]!, part);
        });
      }
    }
    if (sights && !isWood) {
      for (const box of sights.boxes ?? []) addBox(pack, box.low, box.high);
      if (sights.hole) addRing(pack, sights.rear, sights.hole);
    }

    const count = pack.count("indices") - first;
    if (count === 0) continue;
    const steel = { tint: piece === "rounds" ? BRASS : STEEL, kind: "steel" };
    const look = isWood ? { tint: name === "p38" ? DARK : WALNUT, kind: wood } : steel;
    pack.add("parts", { first, count, material: pack.add("material", look) });
  }

  const file = piece === "body" ? name : `${name}${piece[0]!.toUpperCase()}${piece.slice(1)}`;
  await pack.write(`${output}/${file}.kengi`);
  const [low, high] = [reach.low, reach.high].map(place => place.map(part => part.toFixed(3)).join(" "));
  console.log(`${file}: ${pack.count("indices") / 3} triangles, right, up and ahead from ${low} to ${high}`);
}

function addCorner(pack: Pack, place: Vector3, normal: Vector3): void {
  pack.add("indices", pack.add("vertices", corner(place, normal, alongGrain(place, normal))));
}

function inMetres([right, up, ahead]: Place): Vector3 {
  return [right / 1000, up / 1000, -ahead / 1000];
}

function isWithin({ low, high }: { low: Place; high: Place }, place: Vector3): boolean {
  const found = [place[0] * 1000, place[1] * 1000, -place[2] * 1000];
  return found.every((part, axis) => part > low[axis]! && part < high[axis]!);
}

/** Four corners, seen from outside against the clock. */
function addSide(pack: Pack, corners: Vector3[], normals: Vector3[]): void {
  for (const i of [0, 1, 2, 0, 2, 3]) addCorner(pack, corners[i]!, normals[i]!);
}

function addBox(pack: Pack, low: Place, high: Place): void {
  const [a, b] = [inMetres(low), inMetres(high)];
  for (const axis of [0, 1, 2]) {
    for (const end of [a, b]) {
      const [next, last] = [(axis + 1) % 3, (axis + 2) % 3];
      const corners = [
        [a, a],
        [b, a],
        [b, b],
        [a, b],
      ].map(([first, second]) => {
        const place: Vector3 = [0, 0, 0];
        place[axis] = end[axis]!;
        place[next] = first![next]!;
        place[last] = second![last]!;
        return place;
      });
      const normal: Vector3 = [0, 0, 0];
      normal[axis] = end[axis]! > (a[axis]! + b[axis]!) / 2 ? 1 : -1;
      const looksOut = normal[axis]! > 0 === (b[next]! - a[next]!) * (b[last]! - a[last]!) > 0;
      addSide(pack, looksOut ? corners : corners.reverse(), [normal, normal, normal, normal]);
    }
  }
}

/** Around a hole, with a thickness of a third of it. */
function addRing(pack: Pack, middle: Place, hole: number): void {
  const [sides, outer, half] = [24, hole * 1.4, 1.2];
  const at = (side: number, radius: number, ahead: number): Vector3 => {
    const angle = (side / sides) * 2 * Math.PI;
    return inMetres([middle[0] + Math.cos(angle) * radius, middle[1] + Math.sin(angle) * radius, middle[2] + ahead]);
  };
  const away = (side: number, sign: number): Vector3 => {
    const angle = (side / sides) * 2 * Math.PI;
    return [Math.cos(angle) * sign, Math.sin(angle) * sign, 0];
  };
  for (let i = 0; i < sides; i++) {
    const [back, ahead]: Vector3[] = [
      [0, 0, 1],
      [0, 0, -1],
    ];
    addSide(pack, [at(i, hole, -half), at(i, outer, -half), at(i + 1, outer, -half), at(i + 1, hole, -half)], [back!, back!, back!, back!]);
    addSide(pack, [at(i + 1, hole, half), at(i + 1, outer, half), at(i, outer, half), at(i, hole, half)], [ahead!, ahead!, ahead!, ahead!]);
    addSide(
      pack,
      [at(i, outer, -half), at(i, outer, half), at(i + 1, outer, half), at(i + 1, outer, -half)],
      [away(i, 1), away(i, 1), away(i + 1, 1), away(i + 1, 1)],
    );
    addSide(
      pack,
      [at(i + 1, hole, -half), at(i + 1, hole, half), at(i, hole, half), at(i, hole, -half)],
      [away(i + 1, -1), away(i + 1, -1), away(i, -1), away(i, -1)],
    );
  }
}

/** The grain of the wood runs along the barrel, and that is from left to right in its picture. */
function alongGrain([x, y, z]: Vector3, normal: Vector3): Vector2 {
  return Math.abs(normal[0]) > Math.abs(normal[1]) ? [z, y] : [z, x];
}

function middleOf(numbers: number[]): number {
  return (Math.min(...numbers) + Math.max(...numbers)) / 2;
}
