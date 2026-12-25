// A cask of staves and hoops, and three of them on a stand.
import { lying, placed, rolled, Thing, type Frame } from "../../../engine/scene/authoring/thing.ts";
import type { Vector2, Vector3 } from "../../../engine/scene/authoring/vectors.ts";
import { BRASS, OAK, OLD_IRON } from "./looks.ts";

const HALF = 0.5;
const BELLY = 0.398;
const END = 0.33;
const STAVES = 20;
/** How deep a head is set into the ends of the staves, and how thick those are there. */
const DEEP = 0.035;
const RIM = 0.02;

/** Where each hoop is, how wide it is, both from the middle to an end. */
const HOOPS: [number, number][] = [
  [0.482, 0.03],
  [0.36, 0.034],
  [0.17, 0.034],
];
const IRON = 0.004;
/** Hardly any light gets between two boards. */
const GROOVE = 0.08;

/** How far staves reach from the axis, that far ahead of the middle. */
function reachAt(ahead: number): number {
  return BELLY - (BELLY - END) * (ahead / HALF) ** 2;
}

/** Around the middle of the frame, with its tap ahead. */
export function cask(thing: Thing, frame: Frame): void {
  const dye = thing.between(0.62, 0.85);
  const place = rolled(frame, thing.between(0, 2 * Math.PI));
  for (let stave = 0; stave < STAVES; stave++) addStave(thing, place, stave, dye * thing.between(0.8, 1.15));

  for (const [ahead, wide] of HOOPS) for (const sign of [-1, 1]) hoop(thing, place, sign * ahead, wide);
  const back: Frame = { ...frame, right: opposite(frame.right), ahead: opposite(frame.ahead) };
  for (const end of [frame, back]) head(thing, { ...end, at: placed(end, [0, 0, HALF - DEEP]) }, dye);
  tap(thing, { ...frame, at: placed(frame, [0, -0.2, HALF - DEEP]) });
}

/** Bent along its length, and round at the edges, so that one sees where the next one begins. */
function addStave(thing: Thing, frame: Frame, stave: number, dye: number): void {
  const [across, along] = [thing.between(0, 5), thing.between(0, 5)];
  const proud = thing.between(-0.0012, 0.0012);
  const outline: Vector2[] = [
    [0, -0.005],
    [0.05, 0],
    [0.5, 0.0015],
    [0.95, 0],
    [1, -0.005],
  ];
  const steps = 6;
  const lines = outline.map(([share, higher]) => {
    const angle = (-2 * Math.PI * (stave + share)) / STAVES;
    return Array.from({ length: steps + 1 }, (_, step): Vector3 => {
      const ahead = HALF * ((2 * step) / steps - 1);
      const far = reachAt(ahead) + higher + proud;
      return placed(frame, [far * Math.cos(angle), far * Math.sin(angle), ahead]);
    });
  });
  const wide = (2 * Math.PI * BELLY) / STAVES;
  thing.sheet(lines, OAK, (line, step) => [across + outline[line]![0] * wide, along + (step / steps) * 2 * HALF], Math.min(1, dye));
}

function hoop(thing: Thing, frame: Frame, ahead: number, wide: number): void {
  const [back, front] = [ahead - wide / 2, ahead + wide / 2];
  const outline: Vector2[] = [
    [reachAt(back) - 0.004, back],
    [reachAt(back) + IRON, back + 0.001],
    [reachAt(front) + IRON, front - 0.001],
    [reachAt(front) - 0.004, front],
  ];
  thing.turned(outline, frame, OLD_IRON, { around: 28, dye: thing.between(0.75, 1) });

  // Its ends lie over each other and are held by two rivets.
  const angle = thing.between(0, 2 * Math.PI);
  for (const side of [-0.035, 0.035]) {
    const out: Vector3 = [Math.cos(angle + side), Math.sin(angle + side), 0];
    const up = placed({ ...frame, at: [0, 0, 0] }, out);
    const place = lying(placed(frame, [out[0] * (reachAt(ahead) + IRON), out[1] * (reachAt(ahead) + IRON), ahead]), frame.ahead, up);
    thing.turned(
      [
        [0.007, -0.002],
        [0.0055, 0.002],
        [0, 0.0032],
      ],
      place,
      OLD_IRON,
      { around: 6 },
    );
  }
}

/** Boards that fill the end, seen from ahead, and the rim of the staves around them. */
function head(thing: Thing, frame: Frame, dye: number): void {
  const rim: Vector2[] = [
    [END - 0.002, DEEP - 0.001],
    [END - RIM, DEEP],
    [END - RIM - 0.004, 0],
  ];
  thing.turned(rim, frame, OAK, { around: 2 * STAVES, dye: dye * 0.9 });

  const count = 5;
  const far = END - RIM;
  const seams = Array.from({ length: count + 1 }, (_, edge) => {
    const isInside = edge > 0 && edge < count;
    return far * ((2 * edge) / count - 1) + (isInside ? thing.between(-0.02, 0.02) : 0);
  });
  for (let board = 0; board < count; board++) {
    const [left, right] = [seams[board]!, seams[board + 1]!];
    const groove = thing.between(0.0004, 0.0018);
    const moved: Vector2 = [thing.between(0, 5), thing.between(0, 5)];
    const flat = outlineBetween(left + groove, right - groove, far);
    const own = Math.min(1, dye * thing.between(0.75, 1.05));
    const faceOf = (points: Vector3[], dye: number) => ({
      points: points.map(point => placed(frame, point)),
      uv: points.map(([x, y]): Vector2 => [moved[0] + x, moved[1] + y]),
      dye,
    });
    const edge = (inner: number, outer: number): Vector3[] => {
      const [high, low] = [highAt(inner, far), highAt(outer, far)];
      const points: Vector3[] = [
        [inner, high, 0],
        [inner, -high, 0],
        [outer, -low, -groove],
        [outer, low, -groove],
      ];
      return outer > inner ? [...points].reverse() : points;
    };
    const edges = [edge(left + groove, left), edge(right - groove, right)];
    thing.add([faceOf(flat, own), ...edges.map(points => faceOf(points, GROOVE))].map(turnedOver), OAK);
  }
}

/** What a circle leaves of the strip between two edges. */
function outlineBetween(left: number, right: number, far: number): Vector3[] {
  const steps = 6;
  const above = Array.from({ length: steps + 1 }, (_, step): Vector3 => {
    const x = right + ((left - right) * step) / steps;
    return [x, highAt(x, far), 0];
  });
  return [...above, ...above.map(([x, y]): Vector3 => [x, -y, 0]).reverse()];
}

function highAt(x: number, far: number): number {
  return Math.sqrt(Math.max(0, far * far - x * x));
}

function tap(thing: Thing, frame: Frame): void {
  const pipe: Vector2[] = [
    [0.022, 0],
    [0.02, 0.012],
    [0.013, 0.02],
    [0.012, 0.085],
    [0.016, 0.09],
    [0.016, 0.105],
    [0, 0.108],
  ];
  thing.turned(pipe, frame, BRASS, { around: 14 });
  const down = lying(placed(frame, [0, 0, 0.08]), frame.ahead, opposite(frame.up));
  thing.turned(
    [
      [0.012, 0],
      [0.01, 0.03],
      [0.0115, 0.045],
      [0.008, 0.045],
      [0.007, 0.03],
    ],
    down,
    BRASS,
    { around: 12 },
  );
  const up = lying(placed(frame, [0, 0, 0.055]), frame.ahead, frame.up);
  thing.turned(
    [
      [0.009, 0],
      [0.008, 0.035],
      [0, 0.036],
    ],
    up,
    BRASS,
    { around: 10 },
  );
  const handle = lying(placed(frame, [0, 0.036, 0.055]), frame.up, frame.right);
  thing.board({ wide: 0.014, thick: 0.008, long: 0.075 }, handle, BRASS, { bevel: 0.003 });
}

/** Two below and one above, on a stand of beams, 1.74 high. The taps are ahead. */
export function casks(seed: number): Thing {
  const thing = new Thing(seed);
  const up: Vector3 = [0, 1, 0];
  const ahead: Vector3 = [0, 0, -1];
  cask(thing, lying([-0.42, 0.66, 0], up, ahead));
  cask(thing, lying([0.42, 0.66, 0], up, ahead));
  cask(thing, lying([0, 1.341, 0.015], up, ahead));

  for (const z of [-0.45, 0.45]) {
    beam(thing, [0, 0.27, z], [1, 0, 0], 1.65);
    for (const x of [-0.79, -0.27, 0.27, 0.79]) beam(thing, [x, 0.118, z], up, 0.236);
    // Wedges keep the casks from rolling away.
    for (const x of [-0.42, 0.42]) for (const side of [-1, 1]) wedge(thing, [x, 0.66, z], side);
  }
  for (const x of [-0.79, 0.79]) beam(thing, [x, 0.12, 0], ahead, 0.86);
  return thing;
}

function beam(thing: Thing, at: Vector3, along: Vector3, long: number): void {
  const above: Vector3 = along[1] === 0 ? [0, 1, 0] : [0, 0, 1];
  thing.board({ wide: 0.068, thick: 0.066, long }, lying(at, above, along), OAK, { dye: thing.between(0.35, 0.5), bevel: 0.006 });
}

/** Touches a cask that has its axis at that place, on its left for -1. */
function wedge(thing: Thing, [x, y, z]: Vector3, side: number): void {
  const [lean, thick] = [side * 0.62, 0.07];
  const away = reachAt(z) + thick / 2;
  const at: Vector3 = [x + away * Math.sin(lean), y - away * Math.cos(lean), z];
  const inward: Vector3 = [-Math.sin(lean), Math.cos(lean), 0];
  thing.board({ wide: 0.1, thick, long: 0.06 }, lying(at, inward, [0, 0, -1]), OAK, { dye: thing.between(0.5, 0.7), bevel: 0.004 });
}

/** Seen from ahead, right and left change places, because ahead comes toward whoever looks. */
function turnedOver<Side extends { points: Vector3[]; uv: Vector2[] }>(side: Side): Side {
  return { ...side, points: [...side.points].reverse(), uv: [...side.uv].reverse() };
}

function opposite([x, y, z]: Vector3): Vector3 {
  return [-x, -y, -z];
}
