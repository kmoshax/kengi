// Finds skin that lies deep under clothes. Nobody sees it until a body bends, and then it comes through them as a dark spot.
//   bun engine/vrm/authoring/hidden.ts <file.vrm> ...
import { type Vector3 } from "../../scene/authoring/vectors.ts";
import { ball, Rays } from "./rays.ts";
import { type Tissue, tissues } from "./tissues.ts";

/** Whoever looks from further away than this, in metres, looks from outside. */
const outside = 0.6;
const directions = ball(96);
/** How far, in metres, skin may go on under clothes behind the last place that can be seen. A hand that bends shows some of it. */
const deepest = 0.1;
/** In square metres. */
const least = 0.0005;

/** In so many directions one looks out of a point that is seen. A single one may only go through the seam between two pieces. */
const enough = 3;

/** Whether anybody can see this point past the clothes. */
export function isSeen(point: Vector3, clothes: Rays): boolean {
  let free = 0;
  for (const along of directions) {
    if (!clothes.hit(point, along, outside)) free++;
    if (free === enough) return true;
  }
  return false;
}

/** How much skin of a person that we made is too deep under the clothes, in square metres. */
export async function hiddenSkin(file: string): Promise<number> {
  const model = await read(file);
  if (!model || model.clothes.length === 0) return 0;
  const clothes = new Rays(model.points, Uint32Array.from(model.clothes));
  const skin = welded(model.points, model.skin);
  const far = fromSeen(skin, clothes);

  let hidden = 0;
  for (const triangle of skin.triangles) {
    if (triangle.every(point => far[point]! > deepest)) hidden += sizeOf(triangle.map(point => skin.points[point]!));
  }
  return hidden < least ? 0 : hidden;
}

interface Skin {
  points: Vector3[];
  triangles: number[][];
}

/** Points at the same place are one, whatever picture lies on them. */
function welded(points: Float32Array, corners: number[]): Skin {
  const numbers = new Map<string, number>();
  const skin: Skin = { points: [], triangles: [] };
  const all = corners.map(corner => {
    const point = [...points.subarray(corner * 3, corner * 3 + 3)] as Vector3;
    const place = point.map(value => Math.round(value * 20000)).join();
    const known = numbers.get(place) ?? skin.points.push(point) - 1;
    numbers.set(place, known);
    return known;
  });
  for (let i = 0; i < all.length; i += 3) skin.triangles.push(all.slice(i, i + 3));
  return skin;
}

/** How far it is over the skin from each point to one that can be seen. */
function fromSeen({ points, triangles }: Skin, clothes: Rays): number[] {
  const beside = points.map(() => new Set<number>());
  for (const triangle of triangles) for (const point of triangle) for (const other of triangle) beside[point]!.add(other);

  const far = points.map(point => (isSeen(point, clothes) ? 0 : Infinity));
  let changed = new Set(points.keys().filter(point => far[point] === 0));
  while (changed.size > 0) {
    const next = new Set<number>();
    for (const from of changed) {
      for (const to of beside[from]!) {
        const way = far[from]! + distance(points[from]!, points[to]!);
        if (way >= far[to]!) continue;
        far[to] = way;
        next.add(to);
      }
    }
    changed = next;
  }
  return far;
}

function distance(a: Vector3, b: Vector3): number {
  return Math.hypot(a[0] - b[0], a[1] - b[1], a[2] - b[2]);
}

/** As Heron does it. */
function sizeOf([a, b, c]: Vector3[]): number {
  const sides = [distance(a!, b!), distance(b!, c!), distance(c!, a!)];
  const half = (sides[0]! + sides[1]! + sides[2]!) / 2;
  return Math.sqrt(Math.max(0, half * (half - sides[0]!) * (half - sides[1]!) * (half - sides[2]!)));
}

/** Nothing for a person from elsewhere, whose clothes have names of their own. */
async function read(file: string): Promise<{ points: Float32Array; skin: number[]; clothes: number[] } | undefined> {
  const bytes = Buffer.from(await Bun.file(file).arrayBuffer());
  const length = bytes.readUInt32LE(12);
  const { asset, accessors, bufferViews, materials, meshes } = JSON.parse(bytes.toString("utf8", 20, 20 + length));
  if (asset.generator !== "kengi") return undefined;

  const binary = 20 + length + 8;
  const bytesOf = (number: number) => {
    const { byteOffset = 0, byteLength } = bufferViews[accessors[number].bufferView];
    return new Uint8Array(bytes.subarray(binary + byteOffset, binary + byteOffset + byteLength)).buffer;
  };
  const parts = meshes.flatMap((mesh: { primitives: object[] }) => mesh.primitives);
  const cornersOf = (wants: (material: string) => boolean): number[] =>
    parts.filter((part: any) => wants(materials[part.material].name)).flatMap((part: any) => [...new Uint32Array(bytesOf(part.indices))]);
  return {
    points: new Float32Array(bytesOf(parts[0].attributes.POSITION)),
    skin: cornersOf(material => material === "skin"),
    clothes: cornersOf(material => !tissues.includes(material as Tissue)),
  };
}

if (import.meta.main) {
  let isFine = true;
  for (const file of process.argv.slice(2)) {
    const hidden = await hiddenSkin(file);
    if (hidden === 0) continue;
    isFine = false;
    console.error(
      `${file}: ${(hidden * 10000).toFixed(0)} square centimetres of skin lie deep under the clothes, and come through when it bends`,
    );
  }
  process.exit(isFine ? 0 : 1);
}
