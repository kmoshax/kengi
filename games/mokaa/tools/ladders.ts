// Finds where people climb. The original marks a thin box in front of each ladder, and says where they look.
import { yawOf } from "../../../engine/scene/authoring/copies.ts";
import { subtract, type Vector3 } from "../../../engine/scene/authoring/vectors.ts";
import { boxAround, type Plane } from "./boxes.ts";
import { parseVector, type Brush, type Bsp } from "./bsp.ts";

/** A box that is turned by its yaw, from where a climber looks at the ladder. */
export interface Ladder {
  name: string;
  middle: Vector3;
  size: Vector3;
  yaw: number;
}

/** The middle of a climber is so near to the ladder, in metres. */
const REACH = 0.85;
/** Hands also find it from a little beside it. */
const BESIDE = 0.12;
/** So far above its top the feet still go up, to get over an edge. */
const ABOVE = 0.15;
/** Whoever stands so far below its lowest rung still gets hold of it. */
const BELOW = 0.8;
/** Other boxes lie flat above a ladder, for whoever climbs down. */
const LOWEST = 1;

/** `planeOf` gives the plane of a part of the level that stands somewhere, in metres. */
export function laddersOf(level: Bsp, planeOf: (plane: number, origin: Vector3) => Plane): Ladder[] {
  return level.entities.flatMap(({ classname, model, origin, angle }) => {
    if (classname !== "func_ladder" || !model) return [];

    const { firstBrush, brushes } = level.models[Number(model.slice(1))]!;
    const boxes = level.brushes.slice(firstBrush, firstBrush + brushes).map(brush => boundsOf(level, brush, parseVector(origin), planeOf));
    const upright = boxes.filter(({ low, high }) => high[1] - low[1] > LOWEST);
    return upright.map(box => ladderIn(box, Number(angle ?? 0)));
  });
}

interface Bounds {
  low: Vector3;
  high: Vector3;
}

function boundsOf(level: Bsp, brush: Brush, origin: Vector3, planeOf: (plane: number, origin: Vector3) => Plane): Bounds {
  const { middle, size, frame } = boxAround(level, [brush], plane => planeOf(plane, origin));
  const half: Vector3 = frame.ahead[0] !== 0 ? [size[2] / 2, size[1] / 2, size[0] / 2] : [size[0] / 2, size[1] / 2, size[2] / 2];
  return { low: subtract(middle, half), high: middle.map((value, axis) => value + half[axis]!) as Vector3 };
}

/** The original's angle says where a climber looks: 0 is along x, and 90 along -z here. */
function ladderIn({ low, high }: Bounds, angle: number): Ladder {
  const from: Vector3 = [-Math.round(Math.cos((angle * Math.PI) / 180)), 0, Math.round(Math.sin((angle * Math.PI) / 180))];
  const middle = low.map((value, axis) => (value + high[axis]!) / 2) as Vector3;
  const isAlongX = from[0] !== 0;
  const [deep, wide] = isAlongX ? [high[0] - low[0], high[2] - low[2]] : [high[2] - low[2], high[0] - low[0]];
  const tall = high[1] - low[1] + BELOW + ABOVE;
  return {
    name: "ladder",
    middle: [middle[0] + (from[0] * REACH) / 2, low[1] - BELOW + tall / 2, middle[2] + (from[2] * REACH) / 2],
    size: [wide + 2 * BESIDE, tall, deep + REACH],
    yaw: yawOf([-from[0], 0, -from[2]]),
  };
}
