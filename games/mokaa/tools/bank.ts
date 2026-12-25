// The earth on which hedges and woods stand. Behind its painted walls the original has nothing, and one sees through ours.
import { add, cross, scale, subtract, unit, type Vector3 } from "../../../engine/scene/authoring/vectors.ts";
import type { Cell, Net, Point } from "./cells.ts";
import { apartOf, between, unevenAt, type LeafyWall, type Post } from "./leafy-walls.ts";

/** How high the earth is so many metres behind the foot of the wall. In between it goes straight. */
type Slope = [behind: number, high: number][];

const WOODLAND: Slope = [
  [-1.5, -0.2],
  [1, 0.1],
  [4, 0.3],
  [9, 0.2],
  [18, 0],
];

/** An old hedge stands on a bank, which people made when they dug the ditch beside it. It is so high that nobody looks through the stems. */
const SLOPES: Record<LeafyWall["kind"], Slope> = {
  hedge: [
    [-0.2, -0.15],
    [0.2, 0.45],
    [0.8, 0.85],
    [1.8, 1.2],
    [2.8, 2],
    [3.6, 1.9],
    [6, 0.6],
    [14, -0.4],
  ],
  wood: WOODLAND,
  "snowy wood": WOODLAND,
};

/** Its cross-sections are so far apart, in metres. */
const STEP = 1.2;
const UNEVEN = 0.12;

/** In metres. */
export function earthBehind(kind: LeafyWall["kind"], behind: number): number {
  const slope = SLOPES[kind];
  const next = slope.findIndex(([far]) => far >= behind);
  if (next <= 0) return slope.at(next)![1];
  const [[near, low], [far, high]] = [slope[next - 1]!, slope[next]!];
  return low + ((high - low) * (behind - near)) / (far - near);
}

/** `units` is how many units of the level a metre has. */
export function bankOf({ kind, posts }: LeafyWall, units: number): Net {
  const sections = posts.slice(1).flatMap((to, i) => {
    const from = posts[i]!;
    const count = Math.max(1, Math.round(apartOf(from, to) / units / STEP));
    return Array.from({ length: count }, (_, number) => between(from, to, number / count));
  });
  sections.push(posts.at(-1)!);

  const slope = SLOPES[kind];
  const deep = slope.length;
  const positions = sections.flatMap(section => slope.map(([behind, high]) => earthAt(section, behind, high, units)));
  const cells = sections.slice(1).flatMap((_, i) =>
    slope.slice(1).map((_, j): Cell => {
      const first = i * deep + j;
      return [first, first + 1, first + deep + 1, first + deep];
    }),
  );
  const at = (section: number, place: number) =>
    positions[Math.min(Math.max(section, 0), sections.length - 1) * deep + Math.min(Math.max(place, 0), deep - 1)]!;
  const points = positions.map((position, i): Point => {
    const [section, place] = [Math.floor(i / deep), i % deep];
    const along = subtract(at(section + 1, place), at(section - 1, place));
    const behind = subtract(at(section, place + 1), at(section, place - 1));
    const normal = unit(cross(along, behind));
    return { position, normal: normal[2] < 0 ? scale(normal, -1) : normal, uv: [0, 0] };
  });
  return { points, cells };
}

function earthAt({ foot, back, deep }: Post, behind: number, high: number, units: number): Vector3 {
  const place = add(foot, scale(back, Math.min(behind * units, deep)));
  return add(place, [0, 0, (high + (unevenAt(place)[0] * 2 - 1) * UNEVEN) * units]);
}
