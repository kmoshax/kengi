// Says which of our own things stands where the original has one of its own.
import { lying, type Frame, type Thing } from "../../../engine/scene/authoring/thing.ts";
import { cross, dot, scale, subtract, unit, type Vector3 } from "../../../engine/scene/authoring/vectors.ts";
import { bulb } from "../things/bulb.ts";
import { casks } from "../things/cask.ts";
import { crate } from "../things/crate.ts";
import type { Brush, Bsp } from "./bsp.ts";

/** So many of each kind differ from each other. */
const VARIANTS = 4;

/** By the name of a model. The number says which of the variants. */
const FOR_MODELS: Record<string, (variant: number) => Thing> = {
  "static/winecasks.tik": casks,
  "static/lightbulb_nowire.tik": bulb,
};

const made = new Map<string, Thing>();

/** Nothing if there is none of ours yet. `count` is how many came before it on this map. */
export function thingFor(model: string, count: number): Thing | undefined {
  const make = FOR_MODELS[model];
  return make && once(`${model} ${count % VARIANTS}`, () => make(count % VARIANTS));
}

interface Plane {
  normal: Vector3;
  far: number;
}

export interface Crate {
  thing: Thing;
  frame: Frame;
  /** Its middle, and half of its sizes to the right, up and back. */
  middle: Vector3;
  half: Vector3;
}

/** A crate of the original is a box with pictures on it. Places are given in metres by `planeOf`. */
export function crateOf(level: Bsp, brush: Brush, planeOf: (plane: number) => Plane, count: number): Crate | undefined {
  const sides = level.sides.slice(brush.firstSide, brush.firstSide + brush.sides);
  const pictures = sides.map(side => level.shaders[side.shader]!.name).filter(isCrate);
  if (pictures.length === 0) return undefined;

  const planes = sides.map(side => planeOf(side.plane));
  const pairs = planes.flatMap(one => planes.filter(other => dot(one.normal, other.normal) < -0.999).map(other => ({ one, other })));
  const above = pairs.find(({ one }) => one.normal[1] > 0.999);
  const upright = pairs.filter(({ one }) => Math.abs(one.normal[1]) < 0.001);
  // Around a brush that is turned the compiler has put the sides of a box along the axes.
  const turned = upright.filter(({ one }) => Math.max(...one.normal.map(Math.abs)) < 0.999);
  const beside = turned.length > 0 ? turned : upright;
  if (!above || beside.length !== 4) return undefined;

  // Which side is in front changes from one to the next, so that those in a pile do not look alike.
  const front = beside[(count + Math.floor(count / VARIANTS)) % 4]!;
  const ahead = front.one.normal;
  const up: Vector3 = [0, 1, 0];
  const right = unit(cross(ahead, up));
  const toRight = beside.find(({ one }) => dot(one.normal, right) > 0.999);
  if (!toRight) return undefined;

  const axes = [toRight, above, front];
  const half = axes.map(({ one, other }) => (one.far + other.far) / 2) as Vector3;
  const middle = axes.reduce<Vector3>(
    (sum, { one, other }) => subtract(sum, scale(one.normal, (other.far - one.far) / 2)),
    [0, 0, 0],
  );
  const size = half.map(value => Math.round(value * 200) / 100) as Vector3;
  const isStrapped = pictures.some(name => name.includes("reinforced"));
  const thing = once(`crate ${size} ${isStrapped} ${count % VARIANTS}`, () => crate(size, count % VARIANTS, isStrapped));
  return { thing, frame: lying(subtract(middle, [0, half[1], 0]), up, ahead), middle, half };
}

export function isCrate(shader: string): boolean {
  return /crate(?!r)/.test(shader);
}

export function isPartOf({ frame, middle, half }: Crate, point: Vector3): boolean {
  const away = subtract(point, middle);
  return [frame.right, frame.up, frame.ahead].every((way, axis) => Math.abs(dot(away, way)) < half[axis]! + 0.01);
}

function once(name: string, make: () => Thing): Thing {
  if (!made.has(name)) made.set(name, make());
  return made.get(name)!;
}
