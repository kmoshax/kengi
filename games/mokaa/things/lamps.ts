// Lamps, lit: bulbs, shades, lanterns. Zero is where the original has it, and most hang, so that they reach down from there.
import type { Look } from "../../../engine/scene/authoring/shapes.ts";
import { lying, placed, Thing, UPRIGHT, type Frame } from "../../../engine/scene/authoring/thing.ts";
import { add, scale, type Vector2, type Vector3 } from "../../../engine/scene/authoring/vectors.ts";
import { BLACK_IRON, BRASS, ENAMEL, GREEN_ENAMEL, GREY_STEEL, LIT_GLASS, MILK_GLASS, SHADE, WAX, WHITE_PAINT } from "./looks.ts";

/** Outlines go upward in it. */
const UP: Frame = lying([0, 0, 0], [0, 0, 1], [0, 1, 0]);

function upAt(at: Vector3): Frame {
  return { ...UP, at };
}

/** A bulb in its socket, around where its light comes from. */
function addBulb(thing: Thing, at: Vector3, size = 1): void {
  const larger = (outline: Vector2[]) => outline.map(([far, high]): Vector2 => [far * size, high * size]);
  const place = upAt(at);

  const round = arc([0, 0], 0.036, -90, 54, 8);
  thing.turned(larger([...round, [0.0165, 0.045], [0.0135, 0.055]]), place, LIT_GLASS, { around: 20 });

  const thread = Array.from({ length: 5 }, (_, i): Vector2[] => [
    [0.0142, 0.056 + i * 0.004],
    [0.0128, 0.058 + i * 0.004],
  ]).flat();
  thing.turned(larger([[0.0125, 0.052], ...thread]), place, BRASS, { around: 16 });
  const socket: Vector2[] = [
    [0.017, 0.074],
    [0.0205, 0.077],
    [0.0205, 0.108],
    [0.013, 0.12],
    [0.006, 0.126],
    [0.004, 0.135],
  ];
  thing.turned(larger(socket), place, BRASS, { around: 18, dye: 0.55 });
}

/** Part of a circle around a place of an outline. 0 degrees is outward, 90 is up. */
function arc([far, high]: Vector2, radius: number, from: number, to: number, steps: number): Vector2[] {
  return Array.from({ length: steps + 1 }, (_, step) => {
    const angle = ((from + ((to - from) * step) / steps) * Math.PI) / 180;
    return [Math.max(0, far + radius * Math.cos(angle)), high + radius * Math.sin(angle)];
  });
}

/** It hangs from a wire that belongs to the map. */
export function bulb(): Thing {
  const thing = new Thing();
  addBulb(thing, [0, 0, 0]);
  return thing;
}

export function bulbOnWire(): Thing {
  const thing = bulb();
  thing.rod(
    [
      [0, 0.13, 0],
      [0.002, 0.4, 0.001],
      [0, 0.64, 0],
    ],
    0.004,
    BLACK_IRON,
  );
  return thing;
}

/** A flat hat of enamelled tin, green outside and white inside. The original has it more than three times too large, and shrinks it. */
export function coveredBulb(): Thing {
  const thing = new Thing();
  const over: Vector2[] = [
    [0.69, -0.012],
    [0.692, 0.004],
    [0.66, 0.024],
    [0.42, 0.13],
    [0.2, 0.235],
    [0.12, 0.275],
    [0.1, 0.3],
    [0.1, 0.355],
    [0, 0.36],
  ];
  const inside: Vector2[] = [
    [0, 0.262],
    [0.12, 0.255],
    [0.2, 0.215],
    [0.42, 0.112],
    [0.66, 0.006],
    [0.69, -0.012],
  ];
  thing.turned(over, UP, GREEN_ENAMEL, { around: 40 });
  thing.turned(inside, UP, ENAMEL, { around: 40 });
  addBulb(thing, [0, 0, 0], 2.9);
  return thing;
}

/** On a wall behind it: a base, a jar of thick glass, and wires around that. */
export function cagedBulb(glass: Look): Thing {
  const thing = new Thing();
  const ahead = { ...UPRIGHT, at: [0, 0.085, 0.09] as Vector3 };
  thing.turned(
    [
      [0.076, 0],
      [0.076, 0.012],
      [0.07, 0.018],
      [0.058, 0.022],
      [0.056, 0.045],
      [0.05, 0.048],
      [0, 0.048],
    ],
    ahead,
    BLACK_IRON,
    { around: 28 },
  );
  thing.turned([[0.042, 0.046], [0.044, 0.06], [0.044, 0.135], ...arc([0.004, 0.135], 0.04, 0, 90, 6), [0, 0.175]], ahead, glass, {
    around: 22,
  });

  const wire = 0.0032;
  for (let side = 0; side < 6; side++) {
    const angle = (side / 6) * 2 * Math.PI;
    const along = arc([0.012, 0.15], 0.043, 0, 90, 5);
    const outline: Vector2[] = [[0.055, 0.04], [0.055, 0.1], ...along, [0, 0.195]];
    thing.rod(
      outline.map(([far, high]) => placed(ahead, [far * Math.cos(angle), far * Math.sin(angle), high])),
      wire,
      BLACK_IRON,
    );
  }
  for (const high of [0.075, 0.13]) thing.rod(ring(ahead, 0.0555, high, 24), wire, BLACK_IRON);
  return thing;
}

/** As ships and tunnels have them: an oval box on a wall, with a dome of thick glass behind wires. */
export function bulkheadLamp(): Thing {
  const thing = new Thing();
  const oval: Frame = { ...UPRIGHT, up: [0, 1.7, 0] };
  thing.turned(
    [
      [0.07, 0],
      [0.07, 0.044],
      [0.066, 0.05],
      [0.058, 0.052],
      [0.056, 0.046],
    ],
    oval,
    GREY_STEEL,
    { around: 32 },
  );
  thing.turned([[0.056, 0.046], ...arc([0.02, 0.046], 0.036, 0, 90, 5), [0, 0.083]], oval, LIT_GLASS, { around: 28 });

  const over = (x: number, y: number): Vector3 => placed(oval, [x, y, 0.05 + 0.062 * Math.sqrt(Math.max(0, 1 - (x * x + y * y) / 0.0038))]);
  const steps = Array.from({ length: 11 }, (_, step) => step / 5 - 1);
  for (const x of [-0.026, 0, 0.026]) {
    const far = Math.sqrt(0.0038 - x * x);
    thing.rod(
      steps.map(step => over(x, step * far)),
      0.0028,
      BLACK_IRON,
    );
  }
  for (const y of [-0.03, 0, 0.03]) {
    const far = Math.sqrt(0.0038 - y * y);
    thing.rod(
      steps.map(step => over(step * far, y)),
      0.0028,
      BLACK_IRON,
    );
  }
  return thing;
}

function ring(frame: Frame, far: number, ahead: number, steps: number): Vector3[] {
  return Array.from({ length: steps + 1 }, (_, step) => {
    const angle = ((step % steps) / steps) * 2 * Math.PI;
    return placed(frame, [far * Math.cos(angle), far * Math.sin(angle), ahead]);
  });
}

/** A bowl of milk glass on three chains, below a cap at the ceiling. */
export function hangingBowl(): Thing {
  const thing = new Thing();
  const rim = 0.19;
  addBowl(thing, 0.205, 0.19, rim);
  thing.turned(
    [
      [0, 0.6],
      [0.02, 0.585],
      [0.03, 0.6],
      [0.062, 0.615],
      [0.07, 0.638],
      [0.07, 0.64],
    ],
    UP,
    BRASS,
    { around: 24 },
  );

  for (const angle of [0, 1, 2].map(third => (third / 3) * 2 * Math.PI)) {
    const out = (far: number, high: number): Vector3 => [far * Math.cos(angle), high, far * Math.sin(angle)];
    chain(thing, out(0.205, rim + 0.008), out(0.024, 0.6));
  }
  return thing;
}

/** With its rim that far out and up. It ends in a knob of brass. */
function addBowl(thing: Thing, far: number, deep: number, rim: number): void {
  const bowl = Array.from({ length: 11 }, (_, step): Vector2 => {
    const angle = (step / 10) * (Math.PI / 2);
    return [far * Math.sin(angle), rim - (deep - 0.02) * Math.cos(angle)];
  });
  thing.turned([...bowl, [far - 0.006, rim + 0.002], [far - 0.02, rim - 0.012], [0, rim - 0.02]], UP, MILK_GLASS, { around: 36 });
  thing.turned(
    [
      [far - 0.002, rim - 0.006],
      [far + 0.006, rim - 0.004],
      [far + 0.006, rim + 0.006],
      [far - 0.004, rim + 0.008],
    ],
    UP,
    BRASS,
    { around: 36 },
  );
  const bottom = rim - deep;
  thing.turned(
    [
      [0, bottom],
      [0.008, bottom + 0.004],
      [0.009, bottom + 0.012],
      [0.005, bottom + 0.018],
      [0.016, bottom + 0.024],
      [0, bottom + 0.028],
    ],
    UP,
    BRASS,
    { around: 12 },
  );
}

/** Links lie across each other. */
function chain(thing: Thing, from: Vector3, to: Vector3, look = BRASS): void {
  const [link, wire] = [0.022, 0.0016];
  const way = to.map((value, axis) => value - from[axis]!) as Vector3;
  const count = Math.round(Math.hypot(...way) / link);
  const [along, up] = [scale(way, 1 / Math.hypot(...way)), unitAcross(way)];
  const right = lying([0, 0, 0], up, along).right;
  for (let i = 0; i < count; i++) {
    const middle = add(from, scale(way, (i + 0.5) / count));
    const across = i % 2 === 0 ? up : right;
    const links = Array.from({ length: 9 }, (_, step) => {
      const angle = ((step % 8) / 8) * 2 * Math.PI;
      return add(middle, add(scale(along, Math.cos(angle) * link * 0.62), scale(across, Math.sin(angle) * 0.0055)));
    });
    thing.rod(links, wire, look, 5);
  }
}

function unitAcross([x, , z]: Vector3): Vector3 {
  const far = Math.hypot(x, z);
  return far < 1e-6 ? [1, 0, 0] : [-z / far, 0, x / far];
}

/** The same bowl right below the ceiling. */
export function ceilingBowl(): Thing {
  const thing = new Thing();
  addBowl(thing, 0.155, 0.12, 0.122);
  thing.turned(
    [
      [0.158, 0.124],
      [0.17, 0.13],
      [0.172, 0.14],
      [0, 0.141],
    ],
    UP,
    WHITE_PAINT,
    { around: 36 },
  );
  return thing;
}

/** A bell of milk glass over a bulb, on an arm that comes out of a plate on the wall behind it. */
export function wallBell(): Thing {
  const thing = new Thing();
  addPlate(thing, [0, 0.14, 0.108], 0.065, 0.13);
  const top: Vector3 = [0, 0.215, -0.03];
  thing.rod(curve([[0, 0.09, 0.1], [0, 0.08, 0.06], [0, 0.2, 0.055], [0, 0.29, 0.01], [0, 0.27, -0.03], top]), 0.0055, BRASS);

  const bell: Vector2[] = [
    [0.088, -0.195],
    [0.09, -0.19],
    [0.075, -0.15],
    [0.06, -0.11],
    [0.053, -0.07],
    [0.042, -0.035],
    [0.024, -0.015],
    [0.02, 0],
  ];
  const inside = bell.map(([far, high]): Vector2 => [Math.max(0, far - 0.004), high - 0.003]).reverse();
  thing.turned(bell, upAt(top), MILK_GLASS, { around: 30 });
  thing.turned(inside, upAt(top), MILK_GLASS, { around: 30 });
  thing.turned(
    [
      [0.024, -0.02],
      [0.026, 0],
      [0.016, 0.014],
      [0.006, 0.02],
    ],
    upAt(top),
    BRASS,
    { around: 20 },
  );
  addBulb(thing, [0, 0.09, -0.03], 0.75);
  return thing;
}

/** Two tulips of milk glass on arms from one plate. */
export function wallTulips(): Thing {
  const thing = new Thing();
  addPlate(thing, [0, 0.12, 0.068], 0.05, 0.11);
  for (const side of [-1, 1]) {
    const foot: Vector3 = [side * 0.105, 0.115, -0.01];
    thing.rod(
      curve([[0, 0.12, 0.06], [side * 0.03, 0.07, 0.02], [side * 0.08, 0.05, -0.01], [side * 0.105, 0.075, -0.01], foot]),
      0.005,
      BRASS,
    );
    thing.turned(
      [
        [0.004, -0.02],
        [0.022, -0.004],
        [0.028, 0.008],
        [0.024, 0.01],
      ],
      upAt(foot),
      BRASS,
      { around: 20 },
    );

    const tulip: Vector2[] = [
      [0.022, 0.008],
      [0.044, 0.03],
      [0.056, 0.07],
      [0.055, 0.11],
      [0.044, 0.16],
      [0.04, 0.19],
      [0.05, 0.235],
      [0.051, 0.24],
    ];
    const inside = tulip.map(([far, high]): Vector2 => [far - 0.003, high]).reverse();
    thing.turned(tulip, upAt(foot), MILK_GLASS, { around: 26 });
    thing.turned(inside, upAt(foot), MILK_GLASS, { around: 26 });
  }
  return thing;
}

/** An oval of brass on the wall. Its middle is there, and it looks ahead. */
function addPlate(thing: Thing, at: Vector3, wide: number, high: number): void {
  const oval: Frame = { ...UPRIGHT, at, up: [0, high / wide, 0] };
  thing.turned(
    [
      [wide, 0],
      [wide, 0.004],
      [wide * 0.85, 0.009],
      [wide * 0.8, 0.007],
      [wide * 0.3, 0.014],
      [0, 0.016],
    ],
    oval,
    BRASS,
    { around: 28 },
  );
}

/** Through all of these places, without corners (Catmull and Rom, 1974). */
function curve(places: Vector3[]): Vector3[] {
  const steps = 5;
  const at = (i: number) => places[Math.min(Math.max(i, 0), places.length - 1)]!;
  const points = places.slice(1).flatMap((_, i) =>
    Array.from({ length: steps }, (_, step) => {
      const [t, before, from, to, after] = [step / steps, at(i - 1), at(i), at(i + 1), at(i + 2)];
      return from.map((value, axis) => {
        const [a, c, d] = [before[axis]!, to[axis]!, after[axis]!];
        return value + 0.5 * t * (c - a + t * (2 * a - 5 * value + 4 * c - d + t * (3 * (value - c) + d - a)));
      }) as Vector3;
    }),
  );
  return [...points, places.at(-1)!];
}

const CORNERS: Vector2[] = [
  [-1, 1],
  [1, 1],
  [1, -1],
  [-1, -1],
];

/** Four of them in a square, from so far out and so high to so far out and so high. */
function addWalls(thing: Thing, at: Vector3, [half, low]: Vector2, [upperHalf, high]: Vector2, look: Look): void {
  const corner = ([x, z]: Vector2, far: number, y: number): Vector3 => add(at, [x * far, y, z * far]);
  const uv: Vector2[] = [
    [0, 0],
    [2 * half, 0],
    [2 * half, high - low],
    [0, high - low],
  ];
  const faces = CORNERS.map((here, i) => {
    const next = CORNERS[(i + 1) % 4]!;
    return { points: [corner(here, half, low), corner(next, half, low), corner(next, upperHalf, high), corner(here, upperHalf, high)], uv };
  });
  thing.add(faces, look);
}

/** Iron with four panes, wider at the top. It is 0.42 high, and its foot is there. */
function addLantern(thing: Thing, at: Vector3): void {
  const [low, high] = [0.066, 0.1];
  const [foot, eaves] = [0.07, 0.29];
  const corner = (x: number, z: number, half: number, y: number): Vector3 => add(at, [x * half, y, z * half]);
  const wall = (half: number, y: number, upperHalf: number, upperY: number, look: Look) =>
    addWalls(thing, at, [half, y], [upperHalf, upperY], look);

  wall(low - 0.004, foot, high - 0.004, eaves, MILK_GLASS);
  wall(0.03, 0, 0.045, 0.02, BLACK_IRON);
  wall(0.045, 0.02, low + 0.006, foot, BLACK_IRON);
  wall(high + 0.018, eaves - 0.004, high + 0.018, eaves + 0.008, BLACK_IRON);
  wall(high + 0.018, eaves + 0.008, 0.035, eaves + 0.085, BLACK_IRON);
  for (const [x, z] of CORNERS) thing.rod([corner(x, z, low, foot), corner(x, z, high, eaves)], 0.006, BLACK_IRON);
  for (const [half, y] of [
    [low, foot],
    [high, eaves],
  ] as Vector2[]) {
    CORNERS.forEach(([x, z], i) => thing.rod([corner(x, z, half, y), corner(...CORNERS[(i + 1) % 4]!, half, y)], 0.006, BLACK_IRON));
  }
  const knob: Vector2[] = [
    [0.034, 0.37],
    [0.04, 0.378],
    [0.03, 0.39],
    [0.014, 0.394],
    [0.02, 0.405],
    [0.014, 0.418],
    [0, 0.42],
  ];
  thing.turned(knob, upAt(at), BLACK_IRON, { around: 16 });
}

/** A lantern on a scrolled arm. The wall is to the right. */
export function lanternOnWall(): Thing {
  const thing = new Thing();
  const lantern: Vector3 = [-0.15, 0.04, 0.01];
  addLantern(thing, lantern);
  const z = 0.01;
  thing.board({ wide: 0.045, thick: 0.012, long: 0.3 }, lying([0.394, 0.59, z], [-1, 0, 0], [0, 1, 0]), BLACK_IRON, { bevel: 0.002 });
  thing.rod(
    [
      [0.39, 0.7, z],
      [-0.15, 0.7, z],
    ],
    0.009,
    BLACK_IRON,
  );
  thing.rod(
    [
      [-0.15, 0.7, z],
      [-0.15, 0.455, z],
    ],
    0.006,
    BLACK_IRON,
  );
  thing.rod(
    curve([
      [0.39, 0.47, z],
      [0.3, 0.49, z],
      [0.18, 0.6, z],
      [0.06, 0.688, z],
      [-0.02, 0.66, z],
      [0, 0.61, z],
      [0.03, 0.63, z],
    ]),
    0.007,
    BLACK_IRON,
  );
  return thing;
}

const POST: Vector2[] = [
  [0.19, 0],
  [0.19, 0.06],
  [0.15, 0.09],
  [0.12, 0.14],
  [0.105, 0.34],
  [0.12, 0.36],
  [0.12, 0.39],
  [0.085, 0.42],
  [0.07, 0.75],
  [0.085, 0.77],
  [0.085, 0.8],
  [0.055, 0.83],
  [0.04, 2.08],
];

/** Cast iron with a globe of milk glass, 2.6 high. */
export function globeOnPost(): Thing {
  const thing = new Thing();
  thing.turned([...POST, [0.06, 2.1], [0.06, 2.13], [0.04, 2.15], [0.08, 2.22], [0.085, 2.25], [0, 2.25]], UP, BLACK_IRON, { around: 24 });
  thing.turned(arc([0, 2.41], 0.18, -66, 90, 16), UP, MILK_GLASS, { around: 36 });
  return thing;
}

/** Three lanterns around a post of cast iron, 2.7 high. One of them is to the right. */
export function lanternsOnPost(): Thing {
  const thing = new Thing();
  thing.turned([...POST, [0.06, 2.1], [0.045, 2.14], [0.035, 2.5], [0.05, 2.52], [0.02, 2.57], [0, 2.6]], UP, BLACK_IRON, { around: 24 });
  for (const third of [0, 1, 2]) {
    const angle = (third / 3) * 2 * Math.PI;
    const out = (far: number, high: number): Vector3 => [far * Math.cos(angle), high, far * Math.sin(angle)];
    thing.rod(curve([out(0.04, 2.03), out(0.16, 2.04), out(0.32, 2.18), out(0.43, 2.18), out(0.48, 2.26)]), 0.012, BLACK_IRON);
    thing.rod(curve([out(0.04, 2.24), out(0.14, 2.24), out(0.24, 2.13)]), 0.008, BLACK_IRON);
    addLantern(thing, out(0.48, 2.26));
  }
  return thing;
}

/** A storm lantern for paraffin, that somebody has put down or hung up by its handle. */
export function stormLantern(): Thing {
  const thing = new Thing();
  const tank: Vector2[] = [
    [0.078, 0],
    [0.08, 0.006],
    [0.08, 0.04],
    [0.074, 0.052],
    [0.045, 0.062],
    [0.045, 0.085],
    [0.052, 0.09],
    [0.052, 0.11],
    [0.04, 0.115],
  ];
  const cap: Vector2[] = [
    [0.034, 0.26],
    [0.055, 0.268],
    [0.055, 0.276],
    [0.036, 0.29],
    [0.036, 0.32],
    [0.046, 0.328],
    [0.03, 0.35],
    [0, 0.355],
  ];
  thing.turned([[0, 0], ...tank], UP, GREEN_ENAMEL, { around: 28 });
  thing.turned(cap, UP, GREEN_ENAMEL, { around: 28 });
  thing.turned(
    [
      [0.036, 0.113],
      [0.05, 0.14],
      [0.056, 0.175],
      [0.05, 0.215],
      [0.036, 0.25],
      [0.034, 0.262],
    ],
    UP,
    MILK_GLASS,
    { around: 26 },
  );

  for (const side of [-1, 1]) {
    const tube: Vector3[] = [
      [0.06, 0.045, 0],
      [0.09, 0.07, 0],
      [0.095, 0.16, 0],
      [0.092, 0.26, 0],
      [0.07, 0.31, 0],
      [0.034, 0.315, 0],
    ];
    thing.rod(curve(tube.map(([x, y, z]): Vector3 => [side * x, y, z])), 0.008, GREEN_ENAMEL);
  }
  thing.rod(
    curve([
      [-0.095, 0.27, 0],
      [-0.085, 0.38, 0],
      [-0.04, 0.455, 0],
      [0.04, 0.455, 0],
      [0.085, 0.38, 0],
      [0.095, 0.27, 0],
    ]),
    0.0022,
    BLACK_IRON,
  );
  return thing;
}

/** On a chain. The original hangs along its own way ahead, which is up. */
export function lanternOnChain(): Thing {
  const upright = new Thing();
  addLantern(upright, [0, -0.79, 0]);
  chain(upright, [0, -0.37, 0], [0, 0, 0], BLACK_IRON);
  return hungAhead(upright);
}

export function lanternChain(): Thing {
  const upright = new Thing();
  chain(upright, [0, 0, 0], [0, 0.48, 0], BLACK_IRON);
  return hungAhead(upright);
}

function hungAhead(upright: Thing): Thing {
  const thing = new Thing();
  thing.take(upright, { at: [0, 0, 0], right: [1, 0, 0], up: [0, 0, -1], ahead: [0, -1, 0] });
  return thing;
}

/** Hangs from its handle, and is lit. */
export function hangingStormLantern(): Thing {
  const thing = stormLantern();
  thing.move([0, -0.465, 0]);
  return thing;
}

/** A small house of brass and glass that stands or hangs by its ring. */
export function brassLantern(): Thing {
  const thing = new Thing();
  const at: Vector3 = [0, 0, -0.05];
  addWalls(thing, at, [0.068, 0], [0.068, 0.018], BRASS);
  addWalls(thing, at, [0.068, 0.018], [0.05, 0.022], BRASS);
  addWalls(thing, at, [0.056, 0.02], [0.056, 0.135], MILK_GLASS);
  addWalls(thing, at, [0.074, 0.133], [0.074, 0.143], BRASS);
  addWalls(thing, at, [0.074, 0.143], [0.03, 0.205], BRASS);
  addWalls(thing, at, [0.038, 0.203], [0.03, 0.225], BRASS);
  addWalls(thing, at, [0.03, 0.225], [0.004, 0.238], BRASS);
  for (const [x, z] of CORNERS) {
    const place = (y: number): Vector3 => add(at, [x * 0.06, y, z * 0.06]);
    thing.rod([place(0.015), place(0.136)], 0.006, BRASS);
  }
  const loop: Frame = { at: add(at, [0, 0.275, 0]), right: [1, 0, 0], up: [0, 1, 0], ahead: [0, 0, -1] };
  thing.rod(ring(loop, 0.04, 0, 20), 0.003, BRASS);
  return thing;
}

/** For a table: a turned foot, and a shade of cloth over the light. */
export function tableLamp(): Thing {
  const thing = new Thing();
  thing.turned(
    [
      [0.11, 0],
      [0.11, 0.012],
      [0.1, 0.02],
      [0.045, 0.032],
      [0.022, 0.05],
      [0.016, 0.09],
      [0.03, 0.15],
      [0.033, 0.19],
      [0.017, 0.26],
      [0.013, 0.32],
      [0.028, 0.35],
      [0.028, 0.365],
      [0.012, 0.38],
      [0.012, 0.47],
    ],
    UP,
    BRASS,
    { around: 28 },
  );
  const shade: Vector2[] = [
    [0.208, 0.46],
    [0.09, 0.72],
  ];
  thing.turned(shade, UP, SHADE, { around: 36 });
  thing.turned(shade.map(([far, high]): Vector2 => [far - 0.003, high]).reverse(), UP, SHADE, { around: 36 });
  for (const [far, high] of shade) thing.rod(ring({ ...UP, at: [0, high, 0] }, far - 0.001, 0, 36), 0.003, BRASS, 6);
  addBulb(thing, [0, 0.56, 0]);
  return thing;
}

export function wallCandles(): Thing {
  const thing = new Thing();
  addPlate(thing, [0, 0.12, 0.062], 0.05, 0.12);
  for (const side of [-1, 1]) {
    const x = side * 0.115;
    thing.rod(
      curve([
        [0, 0.1, 0.055],
        [side * 0.03, 0.07, 0.02],
        [side * 0.085, 0.09, -0.01],
        [x, 0.17, -0.02],
      ]),
      0.005,
      BRASS,
    );
    addCandle(thing, [x, 0.17, -0.02]);
  }
  return thing;
}

/** Its saucer, the wax, and the flame. */
function addCandle(thing: Thing, at: Vector3): void {
  const saucer: Vector2[] = [
    [0.004, 0],
    [0.034, 0.012],
    [0.036, 0.016],
    [0.016, 0.012],
    [0.016, 0.03],
    [0.012, 0.03],
  ];
  const wax: Vector2[] = [
    [0.012, 0.028],
    [0.0115, 0.15],
    [0.009, 0.156],
    [0, 0.153],
  ];
  const flame: Vector2[] = [
    [0.0015, 0.158],
    [0.006, 0.168],
    [0.0065, 0.176],
    [0.004, 0.192],
    [0, 0.21],
  ];
  thing.turned(saucer, upAt(at), BRASS, { around: 20 });
  thing.turned(wax, upAt(at), WAX, { around: 16 });
  thing.turned(flame, upAt(at), LIT_GLASS, { around: 12 });
}

/** Arms with cups of milk glass around a stem that reaches so high. */
export function chandelier(arms: number, far: number, high: number): Thing {
  const thing = new Thing();
  const stem: Vector2[] = [
    [0, 0],
    [0.012, 0.012],
    [0.012, 0.03],
    [0.036, 0.06],
    [0.036, 0.09],
    [0.014, 0.13],
    [0.009, 0.2],
    [0.018, 0.4],
    [0.018, 0.42],
    [0.006, 0.45],
  ];
  thing.turned(stem, UP, BRASS, { around: 20 });
  thing.rod(
    [
      [0, 0.44, 0],
      [0, high, 0],
    ],
    0.006,
    BRASS,
  );

  for (let arm = 0; arm < arms; arm++) {
    const angle = Math.PI + (arm / arms) * 2 * Math.PI;
    const out = (from: number, y: number): Vector3 => [from * Math.cos(angle), y, from * Math.sin(angle)];
    thing.rod(curve([out(0.03, 0.075), out(0.09, 0.12), out(0.16, 0.05), out(far, 0.05), out(far, 0.1)]), 0.006, BRASS);
    addCup(thing, out(far, 0.09));
  }
  return thing;
}

function addCup(thing: Thing, at: Vector3): void {
  const cup: Vector2[] = [
    [0.012, 0],
    [0.045, 0.014],
    [0.066, 0.045],
    [0.074, 0.085],
    [0.082, 0.14],
  ];
  thing.turned(cup, upAt(at), MILK_GLASS, { around: 26 });
  thing.turned(cup.map(([far, high]): Vector2 => [Math.max(0, far - 0.003), high]).reverse(), upAt(at), MILK_GLASS, { around: 26 });
}
