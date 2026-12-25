// Chooses one of our own materials for a surface of the original level, never the original picture.
import { scale, type Vector3 } from "../../../engine/scene/authoring/vectors.ts";
import type { Colours } from "./colours.ts";
import { plain } from "./packs.ts";

export interface Material {
  /** One of `Surface` in engine/shaders/layout.zig. */
  kind: string;
  tint: Vector3;
  /** Its picture shows one whole thing, so it keeps how it was fitted. */
  fitted: boolean;
}

/** What the original says that a surface is made of. */
const PAPER = 0x2000;
const WOOD = 0x4000;
const METAL = 0x8000;
const DIRT = 0x20000;
const GRILL = 0x40000;
const GRASS = 0x80000;
const MUD = 0x100000;
const PUDDLE = 0x200000;
const GLASS = 0x400000;
const GRAVEL = 0x800000;
const SAND = 0x1000000;
const LEAVES = 0x2000000;
const SNOW = 0x4000000;
const CARPET = 0x8000000;

export const MADE_OF_WORDS: Record<string, number> = {
  paper: PAPER,
  wood: WOOD,
  metal: METAL,
  dirt: DIRT,
  grill: GRILL,
  grass: GRASS,
  mud: MUD,
  puddle: PUDDLE,
  glass: GLASS,
  gravel: GRAVEL,
  sand: SAND,
  foliage: LEAVES,
  snow: SNOW,
  carpet: CARPET,
};

/** The original doubles all light, and its pictures are dark for that. */
const BRIGHTER = 2;
/** Nothing real gives back more light, not even snow. */
const BRIGHTEST = 0.85;
/** Colours that differ by less are drawn together. */
const STEP = 0.02;

/** Only where the picture of the original shows one whole thing. */
const FITTED: [RegExp, string][] = [
  [/fence|grate|railing/, "fence"],
  [/crate|^cr1_/, "crate"],
  [/door|gate/, "door"],
  [/^black_/, "barrel"],
];

const MADE_OF: [number, string][] = [
  [GRILL, "fence"],
  [WOOD, "planks"],
  [METAL, "metal"],
  [SNOW | SAND, "sand"],
  [GRASS, "grass"],
  [LEAVES, "leaves"],
  [GRAVEL, "gravel"],
  [DIRT | MUD, "soil"],
  [GLASS | PUDDLE, "tiles"],
  [PAPER | CARPET, "concrete"],
];

/** To the original all of these are stone. */
const STONES: [RegExp, string][] = [
  [/brick|cobb|stonewall/, "brick"],
  [/rubble/, "gravel"],
  [/cliff|rock|crater|boulder/, "rock"],
  [/tile|floor|platestone|stset|street|roof|shingle/, "tiles"],
  [/conc|bunk|pier|cement/, "concrete"],
  [/plaster|wall|tudor|house|grand|flt/, "plaster"],
];

export function materialOf(shader: string, colours: Colours, flagsInLevel = 0): Material {
  const name = plain(shader);
  const known = colours[name];
  const flags = flagsInLevel || (known?.flags ?? 0);
  const tint = tintOf(known?.color ?? [0.2, 0.19, 0.17]);

  const fitted = kindOf(FITTED, name);
  if (fitted) return { kind: fitted, tint, fitted: true };

  const made = MADE_OF.find(([flag]) => flags & flag)?.[1];
  return { kind: made ?? kindOf(STONES, name) ?? "concrete", tint, fitted: false };
}

function kindOf(kinds: [RegExp, string][], name: string): string | undefined {
  const last = name.split("/").at(-1)!;
  return kinds.find(([pattern]) => pattern.test(last))?.[1];
}

function tintOf(average: Vector3): Vector3 {
  const bright = scale(average, BRIGHTER);
  const inReach = scale(bright, Math.min(1, BRIGHTEST / Math.max(...bright)));
  return inReach.map(part => Math.round(part / STEP) * STEP) as Vector3;
}
