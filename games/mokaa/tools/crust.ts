// Makes what has only a surface solid a little way down, cell by cell.
import type { Pack } from "../../../engine/scene/authoring/pack.ts";
import { cross, dot, length, scale, subtract, unit, type Vector3 } from "../../../engine/scene/authoring/vectors.ts";
import type { Net } from "./cells.ts";

/** In metres, like everything here. */
const THICK = 0.4;
const FLAT_ENOUGH = 0.01;

export function addCrust(pack: Pack, net: Net, stuff: string): void {
  for (const cell of net.cells) {
    const [a, b, c, d] = cell.map(point => net.points[point]!.position) as [Vector3, Vector3, Vector3, Vector3];
    const outward = net.points[cell[0]]!.normal;

    if (isFlat(a, b, c, d)) addSlab(pack, [a, b, c, d], outward, stuff);
    else {
      addSlab(pack, [a, b, c], outward, stuff);
      addSlab(pack, [a, c, d], outward, stuff);
    }
  }
}

function isFlat(a: Vector3, b: Vector3, c: Vector3, d: Vector3): boolean {
  const across = cross(subtract(b, a), subtract(c, a));
  return length(across) > 1e-6 && Math.abs(dot(unit(across), subtract(d, a))) < FLAT_ENOUGH;
}

/** `corners` go around it. */
function addSlab(pack: Pack, corners: Vector3[], outward: Vector3, stuff: string): void {
  const across = cross(subtract(corners[1]!, corners[0]!), subtract(corners[2]!, corners[0]!));
  if (length(across) < 1e-6) return;

  const turn = dot(across, outward) > 0 ? 1 : -1;
  const up = scale(unit(across), turn);
  const top = Math.max(...corners.map(corner => dot(up, corner)));

  const first = pack.add("faces", { normal: up, far: top });
  pack.add("faces", { normal: scale(up, -1), far: THICK - top });
  corners.forEach((from, i) => {
    const edge = subtract(corners[(i + 1) % corners.length]!, from);
    if (length(edge) < 1e-6) return;
    const aside = unit(cross(scale(edge, turn), up));
    pack.add("faces", { normal: aside, far: dot(aside, from) });
  });

  const all = [...corners, ...corners.map(corner => subtract(corner, scale(up, THICK)))];
  const reach = (pick: (...values: number[]) => number) => [0, 1, 2].map(axis => pick(...all.map(corner => corner[axis]!))) as Vector3;
  const count = pack.count("faces") - first;
  pack.add("solids", { low: reach(Math.min), high: reach(Math.max), first, planes: { count, lets_rays_through: false }, stuff });
}
