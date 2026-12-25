#!/usr/bin/env bun
// Writes each gun as a .kengi shape that the game can hold:
//   bun games/mokaa/tools/gun-things.ts <guns.json of gun-shapes.ts> <out folder>
// Metres, with up at +y, right at +x and the muzzle toward -z. Zero is the end of the stock, or the back of the grip of a pistol, at the height
// of the barrel. They are made from files of the original game, so they stay in local/.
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

const STEEL = [0.05, 0.052, 0.058] as const;
const WALNUT = [0.13, 0.062, 0.03] as const;
/** The grips of the P38 are of dark plastic. */
const DARK = [0.022, 0.015, 0.012] as const;

const [shapes, output] = process.argv.slice(2);
if (!shapes || !output) {
  console.error("bun games/mokaa/tools/gun-things.ts <guns.json> <out folder>");
  process.exit(2);
}

const triangles = `${tmpdir()}/kengi-guns-${process.pid}.json`;
await $`blender -b --python-exit-code 1 -P ${import.meta.dir}/gun-things.py -- ${shapes} ${triangles}`.quiet();
const guns: Record<string, Triangle[]> = await Bun.file(triangles).json();
await Bun.file(triangles).delete();
for (const [name, gun] of Object.entries(guns)) await write(name, gun);

async function write(name: string, gun: Triangle[]): Promise<void> {
  const places = gun.flatMap(triangle => triangle.corners);
  const back = Math.min(...places.map(([ahead]) => ahead!));
  const front = Math.max(...places.map(([ahead]) => ahead!));
  const muzzle = places.filter(([ahead]) => ahead! > front - 0.002);
  const left = middleOf(muzzle.map(place => place[1]!));
  const up = middleOf(muzzle.map(place => place[2]!));

  const pack = new Pack();
  const wood = pack.scan("wood_table_001", 0.5, "matched");
  for (const isWood of [false, true]) {
    const first = pack.count("indices");
    for (const triangle of gun.filter(one => one.isWood === isWood)) {
      for (const [x, y, z, normalX, normalY, normalZ] of triangle.corners as [number, number, number, number, number, number][]) {
        const place: Vector3 = [left - y, z - up, back - x];
        const normal: Vector3 = [-normalY, normalZ, -normalX];
        pack.add("indices", pack.add("vertices", corner(place, normal, alongGrain(place, normal))));
      }
    }

    const count = pack.count("indices") - first;
    if (count === 0) continue;
    const look = isWood ? { tint: name === "p38" ? DARK : WALNUT, kind: wood } : { tint: STEEL, kind: "metal" };
    pack.add("parts", { first, count, material: pack.add("material", look) });
  }
  await pack.write(`${output}/${name}.kengi`);
  console.log(`${name}: ${gun.length} triangles, ${(front - back).toFixed(3)} m`);
}

/** The grain of the wood runs along the barrel, and that is from left to right in its picture. */
function alongGrain([x, y, z]: Vector3, normal: Vector3): Vector2 {
  return Math.abs(normal[0]) > Math.abs(normal[1]) ? [z, y] : [z, x];
}

function middleOf(numbers: number[]): number {
  return (Math.min(...numbers) + Math.max(...numbers)) / 2;
}
