// Where plants stand on a level. The original paints its hedges and the edges of its woods on flat walls, and gives its trees a few leaves.
// Of all those only the places are taken. greenery.kf says what grows there.
import { add, scale, type Vector3 } from "../../../engine/scene/authoring/vectors.ts";
import { earthBehind } from "./bank.ts";
import type { Bsp } from "./bsp.ts";
import { apartOf, between, distanceTo, unevenAt, type LeafyWall } from "./leafy-walls.ts";
import { plain, type Packs } from "./packs.ts";
import { shapeOf } from "./shape.ts";

/** In the places and directions of the level, but `high` is in metres. */
export interface Growing {
  kind: Green;
  foot: Vector3;
  yaw: number;
  high: number;
}

/** How high each of them is in greenery.kf, in metres. */
export const GROWN = { hazel: 5, hawthorn: 4.5, oak: 15, beech: 18, bush: 1.6, spruce: 14, pole: 16, palm: 8, yucca: 4.8, tuft: 0.4 };
export type Green = keyof typeof GROWN;

const PLANT = /\/(tree|bush)_/;

const PROPS: [RegExp, Green][] = [
  [/tree_oak/, "oak"],
  [/tree_winter_\w*trunk/, "pole"],
  [/tree_(winter|juniper)/, "spruce"],
  [/tree_\w*palm/, "palm"],
  [/tree_\w*yucca/, "yucca"],
  [/tree_/, "beech"],
  [/bush_full/, "hazel"],
  [/bush_buckthorn/, "hawthorn"],
  [/bush_/, "bush"],
];

/** People are 94 units tall there and 1.8 m here. */
export const UNITS = 94 / 1.8;

/** A row of plants along a wall, in metres. */
interface Row {
  apart: number;
  /** How far behind the wall they stand, and by how much that varies. */
  behind: number;
  uneven: number;
  /** From the lowest to the highest, compared with the wall. */
  high: [number, number];
  kinds: Green[];
  /** Not where a hedge stands in front, because nobody would see them. */
  isLow?: boolean;
}

const ROWS: Record<LeafyWall["kind"], Row[]> = {
  hedge: [
    { apart: 1.4, behind: 2, uneven: 0.4, high: [0.5, 0.75], kinds: ["hazel", "hawthorn", "hazel"] },
    { apart: 1.2, behind: 0.9, uneven: 0.2, high: [0.2, 0.36], kinds: ["bush", "bush", "hawthorn"] },
    // Grass hangs over the edge of the bank.
    { apart: 0.7, behind: 0.5, uneven: 0.5, high: [0.05, 0.09], kinds: ["tuft"] },
  ],
  /** Below the crowns bushes close a wood at its edge. */
  wood: [
    { apart: 7, behind: 4, uneven: 1, high: [0.6, 0.9], kinds: ["oak", "beech"] },
    { apart: 2.4, behind: 1.5, uneven: 0.6, high: [0.15, 0.28], kinds: ["hazel", "hawthorn", "hazel"], isLow: true },
  ],
  "snowy wood": [
    { apart: 4, behind: 1.5, uneven: 1.2, high: [0.45, 0.9], kinds: ["spruce"] },
    { apart: 5, behind: 6, uneven: 1.5, high: [0.8, 1.1], kinds: ["spruce"] },
  ],
};

export function isPlant(model: string): boolean {
  return PLANT.test(model);
}

export async function greeneryOf(level: Bsp, walls: LeafyWall[], packs: Packs): Promise<Growing[]> {
  const planted: Growing[] = [];
  const hedges = walls.filter(({ kind }) => kind === "hedge");
  for (const wall of walls) {
    const isHidden = isBehind(wall, hedges);
    for (const row of ROWS[wall.kind]) if (!(isHidden && row.isLow)) plantAlong(wall, row, planted);
  }
  return [...planted, ...(await propsOf(level, packs))];
}

function isBehind({ posts }: LeafyWall, hedges: LeafyWall[]): boolean {
  const { foot, back } = posts[posts.length >> 1]!;
  return hedges.some(hedge => distanceTo(hedge.posts, foot, scale(back, -1)) < 8 * UNITS);
}

/** Trees and bushes keep their height. */
async function propsOf(level: Bsp, packs: Packs): Promise<Growing[]> {
  const heights = new Map<string, number>();
  const growing: Growing[] = [];
  for (const { model, origin, angles, scale: size } of level.props) {
    const name = plain(model);
    if (!isPlant(name)) continue;

    if (!heights.has(name)) heights.set(name, await heightOf(packs, name));
    const [, kind] = PROPS.find(([known]) => known.test(name))!;
    growing.push({ kind, foot: origin, yaw: (angles[1] * Math.PI) / 180, high: (heights.get(name)! * size) / UNITS });
  }
  return growing;
}

/** Above its own foot, in units of the level. */
async function heightOf(packs: Packs, model: string): Promise<number> {
  const shape = await shapeOf(packs, model);
  const heights = shape?.surfaces.flatMap(({ points }) => points.map(({ position }) => position[2])) ?? [];
  return heights.reduce((most, height) => Math.max(most, height), 1);
}

function plantAlong({ kind: ground, posts }: LeafyWall, row: Row, planted: Growing[]): void {
  posts.slice(1).forEach((to, i) => {
    const from = posts[i]!;
    const count = Math.max(1, Math.round(apartOf(from, to) / UNITS / row.apart));
    for (let number = 0; number < count; number++) {
      const post = between(from, to, (number + 0.5) / count);
      const [first, second, third] = unevenAt(post.foot);
      const behind = row.behind + (first * 2 - 1) * row.uneven;
      if (behind * UNITS > post.deep) continue;

      const foot = add(add(post.foot, scale(post.back, behind * UNITS)), [0, 0, earthBehind(ground, behind) * UNITS]);
      const high = (post.high / UNITS) * (row.high[0] + (row.high[1] - row.high[0]) * second);
      const kind = row.kinds[Math.floor(third * row.kinds.length)]!;
      if (!planted.some(other => isTogether(other, foot, high, row))) planted.push({ kind, foot, yaw: first * 7, high });
    }
  });
}

/** Where walls meet, plants keep their distance. */
function isTogether(other: Growing, foot: Vector3, high: number, { apart }: Row): boolean {
  const far = Math.hypot(other.foot[0] - foot[0], other.foot[1] - foot[1]) / UNITS;
  return far < apart * 0.5 && other.high > high * 0.7 && other.high < high * 1.4;
}
