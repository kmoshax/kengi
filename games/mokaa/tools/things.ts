// Says which of our own things stands where the original has one of its own.
import type { Frame, Thing } from "../../../engine/scene/authoring/thing.ts";
import type { Vector3 } from "../../../engine/scene/authoring/vectors.ts";
import { casks } from "../things/cask.ts";
import { crate } from "../things/crate.ts";
import * as doors from "../things/doors.ts";
import { evenRows, windowOf, type Form } from "../things/windows.ts";
import * as lamps from "../things/lamps.ts";
import * as looks from "../things/looks.ts";
import * as wire from "../things/wire.ts";
import { boxAround, boxOf, isInside, type Box, type Plane } from "./boxes.ts";
import type { Brush, Bsp } from "./bsp.ts";
import { FURNISHINGS } from "./furnishings.ts";

/** So many of each kind differ from each other. */
const VARIANTS = 4;

/** By the name of a model. The number says which of the variants. */
const FOR_MODELS: Record<string, (variant: number) => Thing> = {
  ...FURNISHINGS,
  "static/nazi_crate.tik": variant => crate([1.1, 0.35, 0.46], variant, true),
  "static/winecasks.tik": casks,
  "static/lightbulb_nowire.tik": lamps.bulb,
  "static/lightbulb_on_wire_short.tik": lamps.bulbOnWire,
  "static/lightbulb_covered_nowire.tik": lamps.coveredBulb,
  "static/lightbulb_caged.tik": () => lamps.cagedBulb(looks.LIT_GLASS),
  "lights/lightbulb_caged.tik": () => lamps.cagedBulb(looks.LIT_GLASS),
  "static/static_cagelight.tik": lamps.bulkheadLamp,
  "static/static_cagelight_shadow.tik": lamps.bulkheadLamp,
  "lights/wallsconce-frosted.tik": lamps.wallTulips,
  "lights/hanglamp.tik": lamps.hangingBowl,
  "lights/ceilinglamp1.tik": lamps.ceilingBowl,
  "lights/wallsconce-single.tik": lamps.wallBell,
  "lights/wallsconce-cutglass.tik": lamps.wallTulips,
  "static/lightpost_sidemounted.tik": lamps.lanternOnWall,
  "static/lightpost_globe.tik": lamps.globeOnPost,
  "static/lightpost_triple.tik": lamps.lanternsOnPost,
  "static/german_lantern.tik": lamps.stormLantern,
  "lights/swinging_lantern.tik": lamps.hangingStormLantern,
  "lights/lightbulb_caged_red.tik": () => lamps.cagedBulb(looks.RED_SIGNAL),
  "lights/lightbulb_caged_green.tik": () => lamps.cagedBulb(looks.GREEN_SIGNAL),
  "static/maltalantern.tik": lamps.lanternOnChain,
  "static/maltalanternchain.tik": lamps.lanternChain,
  "static/lightbulb_desertcage.tik": lamps.brassLantern,
  "lights/glasslamp.tik": lamps.tableLamp,
  "lights/wallsconce-candle.tik": lamps.wallCandles,
  "lights/hang3lamp.tik": () => lamps.chandelier(3, 0.255, 0.79),
  "lights/hang5lamp.tik": () => lamps.chandelier(5, 0.255, 0.5),
  "static/lightpost_tripler_winter.tik": lamps.lanternsOnPost,
  "static/lightpost_sidemounted_winter.tik": lamps.lanternOnWall,
  "static/barbwire.tik": variant => wire.coils(-2, 2, variant),
  "static/barbwire_long.tik": variant => wire.coils(-6.37, 2.41, variant),
  "static/barbwire_two_post.tik": variant => wire.coilsBetweenPosts(-2.2, 2.16, variant),
  "static/barbwire_long_two_post.tik": variant => wire.coilsBetweenPosts(-4.7, 4.37, variant),
  "static/barbwire_post.tik": wire.leaningPost,
  "static/barbwire_tetra_post.tik": wire.threePoles,
};

interface Kind {
  /** What the original paints on such a box. */
  pictures: RegExp;
  /** The least and the most of its width, height and depth, in metres. Larger boxes are walls with a picture on them. */
  least: Vector3;
  most: Vector3;
  /** Whether each of its sides can be in front. */
  hasNoFront?: boolean;
  make(size: Vector3, variant: number): Thing;
}

const DOOR = { least: [0.6, 1.7, 0.03] as Vector3, most: [1.7, 3.2, 0.16] as Vector3 };
const SHUTTER = { least: [0.3, 0.7, 0.03] as Vector3, most: [1.6, 3, 0.16] as Vector3 };
const CRATE = { least: [0.2, 0.2, 0.2] as Vector3, most: [3, 3, 3] as Vector3, hasNoFront: true };
const STUDDED = { hasStuds: true };

const WINDOW = { least: [0.5, 0.7, 0.03] as Vector3, most: [1.9, 3, 0.62] as Vector3 };

function windowed(pictures: RegExp, form: Form): Kind {
  return { ...WINDOW, pictures, make: (size, variant) => windowOf(size, form, variant * 10) };
}

const { WHITEWASH, BLUE_PAINT, CREAM_PAINT, GREEN_PAINT, GREY_PINE, STAINED_PINE, BLACK_IRON } = looks;
const DARK = { glass: looks.DARK_ROOM, leaves: 1, bar: 0.022 };

const FOR_WINDOWS: Kind[] = [
  windowed(/mohcommon\/jh_window1$/, {
    ...{ frame: BLUE_PAINT, sash: BLUE_PAINT, border: 0.03, bar: 0.02 },
    ...{ leaves: 2, columns: 1, rows: [0.18, 0.21, 0.2, 0.2, 0.21], glass: looks.STRAW_BLIND },
  }),
  windowed(/panedwindow1$/, { ...DARK, frame: STAINED_PINE, sash: CREAM_PAINT, border: 0.07, columns: 3, rows: evenRows(5) }),
  windowed(/jh_gtwindow1$/, { ...DARK, frame: WHITEWASH, sash: WHITEWASH, border: 0.09, columns: 4, rows: evenRows(6) }),
  windowed(/jh_window2$/, {
    ...{ frame: WHITEWASH, sash: GREEN_PAINT, border: 0.12, bar: 0.022 },
    ...{ leaves: 2, columns: 1, rows: [0.25, 0.25, 0.25, 0.25], glass: looks.CURTAINS },
  }),
  windowed(/hollwindow_f1$/, {
    ...{ frame: GREY_PINE, sash: CREAM_PAINT, border: 0.06, bar: 0.022 },
    ...{ leaves: 2, columns: 1, rows: evenRows(4), glass: looks.CURTAINS },
  }),
  windowed(/jh_warewindow[13]$/, {
    ...{ frame: BLACK_IRON, sash: BLACK_IRON, border: 0.035, bar: 0.014 },
    ...{ leaves: 1, columns: 5, rows: evenRows(3), glass: looks.FROSTED },
  }),
  windowed(/window4_noalpha$/, { ...DARK, frame: GREY_PINE, sash: STAINED_PINE, border: 0.09, columns: 4, rows: evenRows(4) }),
];

const FOR_BOXES: Kind[] = [
  ...FOR_WINDOWS,
  { ...CRATE, pictures: /crate_reinforced/, make: (size, variant) => crate(size, variant, true) },
  { ...CRATE, pictures: /crate(?!r)/, make: (size, variant) => crate(size, variant, false) },
  { ...DOOR, pictures: /cellardoor|afrikadoorwrk/, make: (size, variant) => doors.plankDoor(size, looks.OAK, variant) },
  { ...DOOR, pictures: /doorold_1a$/, make: (size, variant) => doors.panelDoor(size, looks.OAK, doors.TWO_BY_TWO, variant, STUDDED) },
  {
    ...DOOR,
    pictures: /doorold_1awntr/,
    make: (size, variant) => doors.panelDoor(size, looks.GREY_PINE, doors.TWO_BY_TWO, variant, STUDDED),
  },
  { ...DOOR, pictures: /door_offwhite2/, make: (size, variant) => doors.panelDoor(size, looks.CREAM_PAINT, doors.PAINTED, variant) },
  { ...DOOR, pictures: /door_rorng2$/, make: (size, variant) => doors.panelDoor(size, looks.RED_PAINT, doors.PAINTED, variant) },
  {
    ...DOOR,
    pictures: /interior_door[12]$|doubledoor2a$|jh_door1$/,
    make: (size, variant) => doors.panelDoor(size, looks.OAK, doors.TWO, variant),
  },
  { ...DOOR, pictures: /snodoor3$/i, make: (size, variant) => doors.panelDoor(size, looks.GREEN_PAINT, doors.PAINTED, variant) },
  { ...DOOR, pictures: /frenchdoor_wood1$/, make: (size, variant) => doors.panelDoor(size, looks.STAINED_PINE, doors.GLAZED, variant) },
  { ...DOOR, pictures: /mohtest\/door5$/, make: (size, variant) => doors.panelDoor(size, looks.CREAM_PAINT, doors.GLAZED, variant) },
  { ...DOOR, pictures: /bunker_?door[234]a?$/, make: (size, variant) => doors.steelDoor(size, looks.GREY_STEEL, variant) },
  { ...SHUTTER, pictures: /shutter_set2$/, make: (size, variant) => doors.shutter(size, looks.FADED_PAINT, variant) },
  { ...SHUTTER, pictures: /shutter_w$/, make: (size, variant) => doors.shutter(size, looks.GREY_PINE, variant) },
  { ...SHUTTER, pictures: /general_structure\/shutter$/, make: (size, variant) => doors.shutter(size, looks.GREEN_PAINT, variant) },
];

/** What a part that turns is, when no single box of it is one of the doors above. Wider ones are gates that no hand moves. */
const WIDEST_DOOR = 2.6;
const DOORS_OF_MANY: Pick<Kind, "pictures" | "make">[] = [
  { pictures: /bunker|iron|steel|metal/, make: (size, variant) => doors.steelDoor(size, looks.GREY_STEEL, variant) },
  { pictures: /./, make: (size, variant) => doors.plankDoor(size, looks.GREY_PINE, variant) },
];

const made = new Map<string, Thing>();

/** Nothing if there is none of ours yet. `count` is how many came before it on this map. */
export function thingFor(model: string, count: number): Thing | undefined {
  const make = FOR_MODELS[model];
  return make && once(`${model} ${count % VARIANTS}`, () => make(count % VARIANTS));
}

/** One of our things that stands where a box of the original is. */
export interface Replaced {
  thing: Thing;
  frame: Frame;
  box: Box;
  /** The numbers of the pictures on that box. */
  shaders: Set<number>;
}

/** Nothing if the original really means a wall. Places are given in metres by `planeOf`. */
export function thingForBox(level: Bsp, brush: Brush, planeOf: (plane: number) => Plane, count: number): Replaced | undefined {
  const shaders = new Set(level.sides.slice(brush.firstSide, brush.firstSide + brush.sides).map(side => side.shader));
  const names = [...shaders].map(shader => level.shaders[shader]!.name);
  const kind = FOR_BOXES.find(({ pictures }) => names.some(name => pictures.test(name)));
  if (!kind) return undefined;

  // Those in a pile shall not look alike, so that the side that is in front changes from one to the next.
  const box = boxOf(level, brush, planeOf, kind.hasNoFront ? (count + Math.floor(count / VARIANTS)) % 4 : undefined);
  if (!box || !box.size.every((value, axis) => value >= kind.least[axis]! && value <= kind.most[axis]!)) return undefined;

  const size = box.size.map(value => Math.round(value * 100) / 100) as Vector3;
  const thing = once(`${kind.pictures} ${size} ${count % VARIANTS}`, () => kind.make(size, count % VARIANTS));
  return { thing, frame: box.frame, box, shaders };
}

/** Something that turns in the original, made of all these brushes. */
export function doorFor(
  level: Bsp,
  brushes: Brush[],
  planeOf: (plane: number) => Plane,
  count: number,
): Omit<Replaced, "shaders"> | undefined {
  for (const brush of brushes) {
    const known = thingForBox(level, brush, planeOf, count);
    if (known) return known;
  }

  const box = boxAround(level, brushes, planeOf);
  if (box.size[0] > WIDEST_DOOR) return undefined;
  const names = brushes.flatMap(brush => level.sides.slice(brush.firstSide, brush.firstSide + brush.sides)).map(nameOf(level));
  const { pictures, make } = DOORS_OF_MANY.find(({ pictures }) => names.some(name => pictures.test(name)))!;
  const size: Vector3 = [box.size[0], box.size[1], Math.max(box.size[2], 0.05)];
  return { thing: once(`${pictures} ${size} ${count % VARIANTS}`, () => make(size, count % VARIANTS)), frame: box.frame, box };
}

function nameOf(level: Bsp): (side: { shader: number }) => string {
  return ({ shader }) => level.shaders[shader]!.name;
}

/** Whether something of the original is a side of the box that was replaced. */
export function isReplaced({ box, shaders }: Replaced, shader: number, points: Vector3[]): boolean {
  return shaders.has(shader) && points.every(point => isInside(box, point));
}

function once(name: string, make: () => Thing): Thing {
  if (!made.has(name)) made.set(name, make());
  return made.get(name)!;
}
