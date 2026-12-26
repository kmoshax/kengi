// Finds parts of a level that are nothing but a box with pictures on it, such as crates and doors, and says exactly where they are.
import { lying, type Frame } from "../../../engine/scene/authoring/thing.ts";
import { cross, dot, scale, subtract, unit, type Vector3 } from "../../../engine/scene/authoring/vectors.ts";
import type { Brush, Bsp } from "./bsp.ts";

export interface Plane {
  normal: Vector3;
  far: number;
}

export interface Box {
  /** Below its middle, looking at what is in front of it. */
  frame: Frame;
  middle: Vector3;
  /** Its whole width, height and depth, seen from the front. */
  size: Vector3;
}

/** Two sides that look away from each other. */
interface Pair {
  one: Plane;
  other: Plane;
}

/** Any side can be in front: `front` chooses one of the four. Without it the box looks along where it is thinnest. */
export function boxOf(level: Bsp, brush: Brush, planeOf: (plane: number) => Plane, front?: number): Box | undefined {
  const planes = level.sides.slice(brush.firstSide, brush.firstSide + brush.sides).map(side => planeOf(side.plane));
  const pairs = planes.flatMap(one => planes.filter(other => dot(one.normal, other.normal) < -0.999).map(other => ({ one, other })));
  const above = pairs.find(({ one }) => one.normal[1] > 0.999);
  const upright = pairs.filter(({ one }) => Math.abs(one.normal[1]) < 0.001);
  // Around a brush that is turned the compiler has put the sides of a box along the axes.
  const turned = upright.filter(({ one }) => Math.max(...one.normal.map(Math.abs)) < 0.999);
  const beside = turned.length > 0 ? turned : upright;
  if (!above || beside.length !== 4) return undefined;

  const ahead =
    front === undefined ? beside.reduce((thinnest, pair) => (deepOf(pair) < deepOf(thinnest) ? pair : thinnest)) : beside[front]!;
  const up: Vector3 = [0, 1, 0];
  const right = unit(cross(ahead.one.normal, up));
  const toRight = beside.find(({ one }) => dot(one.normal, right) > 0.999);
  if (!toRight) return undefined;

  const axes = [toRight, above, ahead];
  const size = axes.map(deepOf) as Vector3;
  const middle = axes.reduce<Vector3>((sum, { one, other }) => subtract(sum, scale(one.normal, (other.far - one.far) / 2)), [0, 0, 0]);
  return { frame: lying(subtract(middle, [0, size[1] / 2, 0]), up, ahead.one.normal), middle, size };
}

/** Around all of them along the axes, looking along where it is thinner. */
export function boxAround(level: Bsp, brushes: Brush[], planeOf: (plane: number) => Plane): Box {
  const low: Vector3 = [Infinity, Infinity, Infinity];
  const high: Vector3 = [-Infinity, -Infinity, -Infinity];
  for (const brush of brushes) {
    for (const { normal, far } of level.sides.slice(brush.firstSide, brush.firstSide + brush.sides).map(side => planeOf(side.plane))) {
      const axis = normal.findIndex(value => Math.abs(value) > 0.9999);
      if (axis < 0) continue;
      if (normal[axis]! > 0) high[axis] = Math.max(high[axis]!, far);
      else low[axis] = Math.min(low[axis]!, -far);
    }
  }

  const middle = low.map((value, axis) => (value + high[axis]!) / 2) as Vector3;
  const [x, y, z] = subtract(high, low);
  const looksAlongX = x! < z!;
  const ahead: Vector3 = looksAlongX ? [1, 0, 0] : [0, 0, -1];
  const size: Vector3 = looksAlongX ? [z!, y!, x!] : [x!, y!, z!];
  return { frame: lying(subtract(middle, [0, y! / 2, 0]), [0, 1, 0], ahead), middle, size };
}

function deepOf({ one, other }: Pair): number {
  return one.far + other.far;
}

export function isInside({ frame, middle, size }: Box, point: Vector3): boolean {
  const away = subtract(point, middle);
  return [frame.right, frame.up, frame.ahead].every((way, axis) => Math.abs(dot(away, way)) < size[axis]! / 2 + 0.01);
}
