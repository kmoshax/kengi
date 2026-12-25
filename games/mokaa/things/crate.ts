// A box of boards, held together by battens that are nailed onto it.
import type { Look } from "../../../engine/scene/authoring/shapes.ts";
import { lying, placed, rolled, Thing, type Frame } from "../../../engine/scene/authoring/thing.ts";
import type { Vector3 } from "../../../engine/scene/authoring/vectors.ts";
import { GREY_PINE, OLD_IRON, PINE, STAINED_PINE } from "./looks.ts";

const BOARD = { wide: 0.15, thick: 0.018 };
const BATTEN = { wide: 0.085, thick: 0.022 };
const GAP = 0.005;
const NAIL = 0.0065;
const STRAP = { wide: 0.045, thick: 0.0025 };

/** What a crate is made of, what boards it was mended with, and how bright they are. */
interface Wood {
  own: Look;
  mended: Look;
  dye: number;
}

const WOODS: Wood[] = [
  { own: PINE, mended: STAINED_PINE, dye: 0.68 },
  { own: GREY_PINE, mended: PINE, dye: 0.72 },
  { own: STAINED_PINE, mended: GREY_PINE, dye: 0.85 },
  { own: PINE, mended: GREY_PINE, dye: 0.5 },
];

/** Stands on the ground around zero, with its sizes to the right, up and back. */
export function crate([width, height, depth]: Vector3, seed: number, isStrapped: boolean): Thing {
  const thing = new Thing(seed);
  const wood = WOODS[seed % WOODS.length]!;
  const hasBrace = seed % 3 === 1 && !isStrapped;
  const up: Vector3 = [0, 1, 0];
  const middle = height / 2;

  inside(thing, [width, height, depth]);
  for (const sign of [-1, 1]) {
    // Battens in front and at the back are as wide as the crate, and those at its sides fit between them.
    side(thing, wood, lying([0, middle, (sign * depth) / 2], [0, 0, sign], up), width, height, hasBrace);
    side(thing, wood, lying([(sign * width) / 2, middle, 0], [sign, 0, 0], up), depth - 2 * BATTEN.thick, height, false);
  }
  lid(thing, wood, lying([0, height, 0], up, [0, 0, -1]), width - 2 * BATTEN.thick, depth - 2 * BATTEN.thick);
  if (isStrapped) for (const share of [-0.25, 0.25]) strap(thing, share * width, height, depth);
  // Dirt from the ground, more of it lower down.
  thing.darken(([, y]) => 1 - 0.45 * Math.max(0, 1 - y / 0.45) ** 2);
  return thing;
}

/** Iron around the front, the back and the upper side, as far to the right as it is told. */
function strap(thing: Thing, x: number, height: number, depth: number): void {
  const ahead: Vector3 = [0, 0, -1];
  const up: Vector3 = [0, 1, 0];
  const higher = STRAP.thick / 2;
  const cut = { bevel: 0.0008, dye: thing.between(0.75, 1) };
  thing.board({ ...STRAP, long: depth + 2 * STRAP.thick }, lying([x, height + higher, 0], up, ahead), OLD_IRON, cut);

  for (const sign of [-1, 1]) {
    const face: Vector3 = [0, 0, sign];
    const z = sign * (depth / 2 + higher);
    thing.board({ ...STRAP, long: height }, lying([x, height / 2, z], face, up), OLD_IRON, cut);
    for (const y of [0.06, height / 2, height - 0.06]) nail(thing, lying([x, y, z + sign * higher], face, up));
  }
}

/** Dark, for whoever looks through a gap. */
function inside(thing: Thing, [width, height, depth]: Vector3): void {
  const less = 2 * (BOARD.thick + BATTEN.thick - 0.002);
  const size = { wide: width - less, thick: height - less, long: depth - less };
  thing.board(size, lying([0, height / 2, 0], [0, 1, 0], [0, 0, -1]), PINE, { dye: 0.04, bevel: 0.001 });
}

/** Boards that lie one above the other, in a frame of battens. The frame that it is given has its outer side up, and what is up ahead. */
function side(thing: Thing, wood: Wood, frame: Frame, wide: number, high: number, hasBrace: boolean): void {
  const across: Frame = { at: frame.at, right: turnedBack(frame.ahead), up: frame.up, ahead: frame.right };
  boards(thing, wood, across, high, wide - 0.004);

  const upright = high - 2 * BATTEN.wide;
  for (const sign of [-1, 1]) {
    const edge = (sign * (wide - BATTEN.wide)) / 2;
    batten(thing, wood, moved(frame, edge, 0), upright);
    batten(thing, wood, moved(across, (sign * (high - BATTEN.wide)) / 2, 0), wide);
    for (const end of [-1, 1]) nails(thing, moved(frame, edge, (end * (high - BATTEN.wide)) / 2));
  }
  if (hasBrace) brace(thing, wood, frame, wide - 2 * BATTEN.wide, upright);
}

function lid(thing: Thing, wood: Wood, frame: Frame, wide: number, long: number): void {
  boards(thing, wood, frame, wide, long);
  const across: Frame = { at: frame.at, right: turnedBack(frame.ahead), up: frame.up, ahead: frame.right };
  for (const sign of [-1, 1]) {
    batten(thing, wood, moved(across, sign * long * 0.36, 0), wide);
    for (const end of [-1, 1]) nails(thing, moved(across, sign * long * 0.36, end * (wide / 2 - 0.05)));
  }
}

/** Beside each other to the right, below where battens lie. */
function boards(thing: Thing, wood: Wood, frame: Frame, wide: number, long: number): void {
  const count = Math.max(2, Math.round(wide / BOARD.wide));
  const each = wide / count;
  for (let i = 0; i < count; i++) {
    const place = moved(frame, (i + 0.5 - count / 2) * each, 0, -BATTEN.thick - BOARD.thick / 2 + thing.between(-0.0015, 0.0015));
    const look = thing.between(0, 1) < 0.12 ? wood.mended : wood.own;
    const dye = wood.dye * thing.between(0.7, 1.15);
    const size = { wide: each - GAP * thing.between(0.6, 1.6), thick: BOARD.thick, long: long - thing.between(0, 0.006) };
    thing.board(size, rolled(place, thing.between(-0.012, 0.012)), look, { dye, bevel: 0.0025, lies: true });
  }
}

function batten(thing: Thing, wood: Wood, frame: Frame, long: number): void {
  const place = moved(frame, 0, 0, -BATTEN.thick / 2);
  thing.board({ ...BATTEN, long }, place, wood.own, { dye: wood.dye * thing.between(0.65, 0.95), bevel: 0.004, lies: true });
}

/** From corner to corner, a little lower than the frame that it is in. */
function brace(thing: Thing, wood: Wood, frame: Frame, wide: number, high: number): void {
  const angle = Math.atan2(wide - BATTEN.wide, high);
  const [sine, cosine] = [Math.sin(angle), Math.cos(angle)];
  const long = high / cosine - BATTEN.wide * Math.tan(angle);
  const turnedAway: Frame = {
    ...frame,
    right: placed({ ...frame, at: [0, 0, 0] }, [cosine, 0, -sine]),
    ahead: placed({ ...frame, at: [0, 0, 0] }, [sine, 0, cosine]),
  };
  batten(thing, wood, moved(turnedAway, 0, 0, -0.003), long);
}

/** Two in every place where battens meet. */
function nails(thing: Thing, frame: Frame): void {
  for (const sign of [-1, 1]) {
    const [x, z] = [sign * 0.02 + thing.between(-0.004, 0.004), sign * 0.018 + thing.between(-0.004, 0.004)];
    nail(thing, moved(frame, x, z));
  }
}

/** Its head sticks out of the upper side. */
function nail(thing: Thing, { at, right, up, ahead }: Frame): void {
  const outline: [number, number][] = [
    [NAIL, -0.001],
    [NAIL * 0.8, 0.0012],
    [0, 0.0016],
  ];
  thing.turned(outline, { at, right, up: turnedBack(ahead), ahead: up }, OLD_IRON, { around: 7 });
}

function moved(frame: Frame, x: number, z: number, y = 0): Frame {
  return { ...frame, at: placed(frame, [x, y, z]) };
}

function turnedBack([x, y, z]: Vector3): Vector3 {
  return [-x, -y, -z];
}
