// The walls on which the original paints hedges and the edges of its woods: where they stand, and which side of them is behind.
import { add, dot, scale, subtract, unit, type Vector3 } from "../../../engine/scene/authoring/vectors.ts";
import type { Bsp, Surface } from "./bsp.ts";
import type { Point } from "./cells.ts";

const HEDGE = /hedgerow/;
const WOOD = /treeline|treerow/;
const SNOWY = /winter|snow/;

/** Everything is in the units and directions of the level. */
export interface LeafyWall {
  kind: "hedge" | "wood" | "snowy wood";
  /** From the left to the right, for whoever sees it. */
  posts: Post[];
}

/** An upright piece of a wall from its foot to its top. */
export interface Post {
  foot: Vector3;
  high: number;
  /** Level, and away from whoever sees the wall. */
  back: Vector3;
  /** How far there is room behind it, until a wall that looks the other way. */
  deep: number;
}

/** Whether a surface is only a picture of plants. It still stops whoever walks into it. */
export function isLeafyWall(shader: string): boolean {
  return kindOf(shader) !== undefined;
}

function kindOf(shader: string): LeafyWall["kind"] | undefined {
  if (HEDGE.test(shader)) return "hedge";
  if (!WOOD.test(shader)) return undefined;
  return SNOWY.test(shader) ? "snowy wood" : "wood";
}

export function leafyWallsOf(level: Bsp): LeafyWall[] {
  const starts = level.entities.filter(({ classname }) => classname?.startsWith("info_player_")).map(({ origin }) => parse(origin));
  const walls = level.surfaces.flatMap(surface => {
    const kind = kindOf(level.shaders[surface.shader]!.name);
    return kind ? [{ kind, posts: postsOf(level, surface) }] : [];
  });
  return withRoom(joined(walls.filter(({ posts }) => looksAtPeople(posts, starts))));
}

function withRoom(walls: LeafyWall[]): LeafyWall[] {
  return walls.map(({ kind, posts }) => ({ kind, posts: posts.map(post => ({ ...post, deep: roomBehind(post, walls) })) }));
}

function roomBehind({ foot, back }: Post, walls: LeafyWall[]): number {
  return Math.min(...walls.map(({ posts }) => (dot(posts[0]!.back, back) < 0 ? distanceTo(posts, foot, back) : Infinity)));
}

/** How far a wall is from a place, seen from above, or Infinity when it is not on this way. */
export function distanceTo(posts: Post[], from: Vector3, way: Vector3): number {
  const crossings = posts.slice(1).map((to, i) => {
    const start = subtract(posts[i]!.foot, from);
    const along = subtract(to.foot, posts[i]!.foot);
    const turned = way[0] * along[1] - way[1] * along[0];
    const far = (start[0] * along[1] - start[1] * along[0]) / turned;
    const share = (start[0] * way[1] - start[1] * way[0]) / turned;
    return far > 1 && share >= 0 && share <= 1 ? far : Infinity;
  });
  return Math.min(...crossings);
}

/** Where two walls meet, both have the same behind them. */
function joined(walls: LeafyWall[]): LeafyWall[] {
  const placeOf = (kind: string, [x, y]: Vector3) => `${kind} ${Math.round(x / 8)} ${Math.round(y / 8)}`;
  const backs = new Map<string, Vector3>();
  for (const { kind, posts } of walls) {
    for (const { foot, back } of posts) backs.set(placeOf(kind, foot), add(backs.get(placeOf(kind, foot)) ?? [0, 0, 0], back));
  }
  return walls.map(({ kind, posts }) => ({
    kind,
    posts: posts.map(post => ({ ...post, back: level(backs.get(placeOf(kind, post.foot))!) })),
  }));
}

/** Some walls are painted on both sides. The one that counts looks at where people start, and most at those who start near. */
function looksAtPeople(posts: Post[], starts: Vector3[]): boolean {
  const { foot, back } = posts[posts.length >> 1]!;
  const seen = starts.reduce((sum, start) => {
    const [x, y] = subtract(start, foot);
    return sum - Math.sign(x * back[0] + y * back[1]) / (x * x + y * y + 1);
  }, 0);
  return seen >= 0;
}

function postsOf(bsp: Bsp, { firstVertex, vertices, wide }: Surface): Post[] {
  const points = bsp.vertices.slice(firstVertex, firstVertex + vertices);
  const back = level(points.reduce((sum, { normal }) => subtract(sum, normal), [0, 0, 0] as Vector3));
  const along = ({ foot }: Post) => foot[0] * back[1] - foot[1] * back[0];
  return columnsOf(points, wide)
    .map(column => postOf(column, back))
    .sort((a, b) => along(a) - along(b));
}

/** Points above each other. A curved wall is a net of them, `wide` in each row, and a flat one has them in any order. */
function columnsOf(points: Point[], wide: number): Point[][] {
  if (wide > 0) {
    const rows = Array.from({ length: points.length / wide }, (_, row) => points.slice(row * wide, (row + 1) * wide));
    const columns = Array.from({ length: wide }, (_, column) => rows.map(row => row[column]!));
    return rising(columns) > rising(rows) ? columns : rows;
  }
  return [...Map.groupBy(points, ({ position }) => `${Math.round(position[0])} ${Math.round(position[1])}`).values()];
}

function rising(lines: Point[][]): number {
  return lines.reduce((sum, line) => sum + Math.abs(line.at(-1)!.position[2] - line[0]!.position[2]), 0);
}

function postOf(column: Point[], back: Vector3): Post {
  const foot = column.reduce((lowest, { position }) => (position[2] < lowest[2] ? position : lowest), column[0]!.position);
  return { foot, high: Math.max(...column.map(({ position }) => position[2])) - foot[2], back, deep: Infinity };
}

/** `share` of the way from one to the next. */
export function between(from: Post, to: Post, share: number): Post {
  return {
    foot: add(from.foot, scale(subtract(to.foot, from.foot), share)),
    high: from.high + (to.high - from.high) * share,
    back: level(add(from.back, scale(subtract(to.back, from.back), share))),
    deep: Math.min(from.deep, to.deep),
  };
}

/** One for each metre of the way, or more. */
export function postsBetween(from: Post, to: Post): Post[] {
  const count = Math.ceil(apartOf(from, to) / 50);
  return Array.from({ length: count }, (_, number) => between(from, to, (number + 0.5) / count));
}

export function apartOf(from: Post, to: Post): number {
  return Math.hypot(to.foot[0] - from.foot[0], to.foot[1] - from.foot[1]);
}

/** Numbers from 0 to 1 that are always the same for a place. */
export function unevenAt([x, y]: Vector3): Vector3 {
  const own = Bun.hash.wyhash(`${Math.round(x)} ${Math.round(y)}`);
  return [0n, 16n, 32n].map(shift => Number((own >> shift) & 65535n) / 65536) as Vector3;
}

function level([x, y]: Vector3): Vector3 {
  return Math.hypot(x, y) > 0 ? unit([x, y, 0]) : [0, 0, 0];
}

function parse(text = "0 0 0"): Vector3 {
  return text.split(/\s+/).map(Number) as Vector3;
}
