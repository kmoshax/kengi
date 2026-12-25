// Chooses one of our own materials for a surface of the original level, or the one that paint.ts has painted over it.
import { STUFF } from "../../../engine/scene/authoring/shapes.ts";
import { dot, scale, type Vector3 } from "../../../engine/scene/authoring/vectors.ts";
import type { Colours } from "./colours.ts";
import { plain } from "./packs.ts";
import type { Paintings } from "./paint.ts";
import { WITHOUT_TWIGS } from "./snow.ts";

export interface Material {
  /** One of `Surface` in engine/shaders/layout.zig, or a scanned material. */
  kind: string | Scan;
  tint: Vector3;
  /** Its picture shows one whole thing, so it keeps how it was fitted. */
  fitted: boolean;
  /** One of `Stuff` in engine/physics/physics.zig. */
  stuff: string;
  /** One looks through a pane in the holes of its picture. */
  hasPane: boolean;
}

/** A folder in local/materials, how many metres its pictures show from left to right, and one of `Stuff` in engine/physics/physics.zig. */
export interface Scan {
  name: string;
  wide: number;
  stuff: string;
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
const BRIGHTER = 1.6;
/** Painted pictures are more colourful than what they show. */
const CALMER = 0.35;
/** Short grass in summer, with a little of last year's in it. */
const MEADOW: Vector3 = [0.062, 0.078, 0.026];
/** Nothing real gives back more light, not even snow. */
const BRIGHTEST = 0.85;
/** Colours that differ by less are drawn together. */
const STEP = 0.02;

const BRICKS: Scan = { name: "brick_wall_02", wide: 2, stuff: "stone" };
const FIELD_STONES: Scan = { name: "rustic_stone_wall_02", wide: 1.5, stuff: "stone" };
const COBBLES: Scan = { name: "cobblestone_floor_08", wide: 2, stuff: "stone" };
const CLAY_TILES: Scan = { name: "clay_roof_tiles_02", wide: 2.5, stuff: "stone" };
const SHINGLES: Scan = { name: "roof_slates_02", wide: 3, stuff: "wood" };
const PLASTER: Scan = { name: "plaster_grey_04", wide: 1.5, stuff: "stone" };
const CONCRETE: Scan = { name: "concrete_floor_worn_001", wide: 3, stuff: "stone" };
const ROUGH_CONCRETE: Scan = { name: "concrete_wall_006", wide: 2, stuff: "stone" };
const CLIFF: Scan = { name: "rock_face_03", wide: 2.7, stuff: "stone" };
const FLOOR_BOARDS: Scan = { name: "wood_floor_worn", wide: 2, stuff: "wood" };
const BOARDS: Scan = { name: "weathered_planks", wide: 2, stuff: "wood" };
const BEAMS: Scan = { name: "rough_wood", wide: 0.5, stuff: "wood" };
const FURNITURE: Scan = { name: "wood_table_001", wide: 1.5, stuff: "wood" };
const PAINTED_METAL: Scan = { name: "green_metal_rust", wide: 1, stuff: "metal" };
const RUSTY_METAL: Scan = { name: "rusty_metal_02", wide: 1, stuff: "metal" };
const CORRUGATED_IRON: Scan = { name: "corrugated_iron", wide: 1.12, stuff: "metal" };
const CARPETS: Scan = { name: "dirty_carpet", wide: 0.6, stuff: "cloth" };
const RUBBLE: Scan = { name: "brown_mud_dry", wide: 1.3, stuff: "earth" };
const PEBBLES: Scan = { name: "gravelly_sand", wide: 2.48, stuff: "earth" };
const EARTH: Scan = { name: "brown_mud_03", wide: 1.3, stuff: "earth" };
const SHORT_GRASS: Scan = { name: "sparse_grass", wide: 2, stuff: "grass" };
const BEACH: Scan = { name: "damp_beach_sand", wide: 2, stuff: "sand" };
export const FRESH_SNOW: Scan = { name: WITHOUT_TWIGS, wide: 2, stuff: "snow" };

/** Only where the picture of the original shows one whole thing. */
const FITTED: [RegExp, string][] = [
  [/fence|grate|railing/, "netting"],
  [/crate(?!r)|^cr1_/, "framed"],
  [/door|(?<!corru)gate/, "boards"],
  [/^black_/, "ribbed"],
];

/** The names say more than the original does, to which every wall is stone. The first that fits is taken. */
const NAMES: [RegExp, Scan][] = [
  [/corrugat/, CORRUGATED_IRON],
  [/ibeam/, RUSTY_METAL],
  [/interiorwall|wlppr|wpaper|floralwall|tudor|nrmndy|remgn_wall/, PLASTER],
  [/shingle|shngl/, SHINGLES],
  [/tileroof|roof/, CLAY_TILES],
  [/stonewall|rockwall|stonebrick|stonwal/, FIELD_STONES],
  [/cobb|stset|brickstreet|patterntile/, COBBLES],
  [/brick/, BRICKS],
  [/beam|joist|post|timber/, BEAMS],
  [/rubble|rbb?l|crater/, RUBBLE],
  [/riverbed/, PEBBLES],
  [/cliff|rock|boulder/, CLIFF],
  [/bunk|pier|jeff-conc|crackedconc/, ROUGH_CONCRETE],
];

const MADE_OF: [number, Scan | string][] = [
  [GRILL, "netting"],
  [CARPET, CARPETS],
  [SNOW, FRESH_SNOW],
  [SAND, BEACH],
  [GRASS, SHORT_GRASS],
  [LEAVES, "leaves"],
  [GRAVEL, PEBBLES],
  [DIRT, RUBBLE],
  [MUD, EARTH],
  [GLASS, "glass"],
  [PUDDLE, EARTH],
  [PAPER, PLASTER],
];

/** What is left of the walls and floors. */
const REST: [RegExp, Scan][] = [
  [/conc|cement|whsflr|platestone|floor|flr|street|sidewalk|strctr|tile/, CONCRETE],
  [/metal|iron|steel|hull|rust/, PAINTED_METAL],
];

/** Where a wall is broken off. The original paints it nearly black, but it shows of what the wall was built. */
const BROKEN_WALL = /^(wall)?core\d|wallcore/;
const MASONRY: Vector3 = [0.2, 0.175, 0.14];

/** What is painted on top of water, and the name under which the game says what such water looks like. */
const WATERS: [RegExp, string][] = [
  [/^canal_water/, "canal"],
  [/^canal_sludge/, "sludge"],
  [/^subpen_(water|opaque|clear|transition)/, "dock"],
  [/^deepbluesea/, "sea"],
];

/** These look better alone than under a small picture of the same. */
const BETTER_ALONE = new Set([
  ...[COBBLES, CLIFF, FLOOR_BOARDS, BOARDS, CORRUGATED_IRON],
  ...[RUBBLE, PEBBLES, EARTH, SHORT_GRASS, BEACH, FRESH_SNOW],
]);
/** Of these only the large patches of the picture are wanted: every wall has its own, and they hide that a scan repeats. */
const ONLY_PATCHES = new Set([BRICKS, FIELD_STONES, CLAY_TILES, SHINGLES]);

/** What lies under the picture of a surface, and how much is taken from the picture. */
export interface Under {
  scan: Scan;
  takes: "all" | "patches";
}

/** Nothing when the picture is not needed. */
export function underPicture(shader: string, flags: number, isClear: boolean): Under | undefined {
  const name = plain(shader).split("/").at(-1)!;
  if (BROKEN_WALL.test(name) || waterName(name)) return undefined;
  if (firstFor(FITTED, name) || flags & (GRILL | GLASS)) {
    const isMetal = flags & (METAL | GRILL) && !(flags & (WOOD | GLASS));
    return { scan: isMetal ? PAINTED_METAL : FURNITURE, takes: "all" };
  }

  const kind = madeOf(name, flags);
  if (typeof kind === "string") return isClear ? { scan: FURNITURE, takes: "all" } : undefined;
  const hasHoles = isClear && kind !== RUBBLE;
  if (hasHoles || /win(?!ter|d_|tr|nt)/.test(name)) return { scan: kind, takes: "all" };
  if (BETTER_ALONE.has(kind)) return undefined;
  return { scan: kind, takes: ONLY_PATCHES.has(kind) ? "patches" : "all" };
}

export function waterName(shader: string): string | undefined {
  return firstFor(WATERS, plain(shader).split("/").at(-1)!);
}

/** Which of our own materials takes the place of a surface of the original. What stands around says nothing about what it is made of. */
export function materialOf(shader: string, colours: Colours, paintings: Paintings, flagsInLevel = 0): Material {
  const name = plain(shader).split("/").at(-1)!;
  const known = colours[plain(shader)];
  const flags = flagsInLevel || (known?.flags ?? 0);
  const average = BROKEN_WALL.test(name) ? MASONRY : (known?.color ?? ([0.2, 0.19, 0.17] satisfies Vector3));
  const painting = paintings[plain(shader)];
  if (painting) {
    const { stuff, hasPane = false } = painting;
    return { kind: painting, tint: brighterFor(average), fitted: true, stuff, hasPane };
  }

  const fitted = firstFor(FITTED, name);
  const kind = fitted ?? madeOf(name, flags);
  const tint = tintOf(kind === SHORT_GRASS ? greener(average) : average);
  const stuff = typeof kind === "string" ? (STUFF[kind] ?? "unknown") : kind.stuff;
  return { kind, tint, fitted: fitted !== undefined, stuff, hasPane: false };
}

function madeOf(name: string, flags: number): Scan | string {
  if (BROKEN_WALL.test(name)) return FIELD_STONES;
  const named = firstFor(NAMES, name);
  if (named) return named;
  if (flags & WOOD) return /fl|deck/.test(name) ? FLOOR_BOARDS : /plank|board|siding/.test(name) ? BOARDS : FURNITURE;
  if (flags & METAL) return /rust|dirty/.test(name) ? RUSTY_METAL : PAINTED_METAL;
  return MADE_OF.find(([flag]) => flags & flag)?.[1] ?? firstFor(REST, name) ?? PLASTER;
}

function firstFor<Choice>(choices: [RegExp, Choice][], name: string): Choice | undefined {
  return choices.find(([pattern]) => pattern.test(name))?.[1];
}

/** A painted picture has its own colours already. */
function brighterFor(average: Vector3): Vector3 {
  const share = Math.min(BRIGHTER, BRIGHTEST / Math.max(...average));
  const rounded = Math.round(share / STEP) * STEP;
  return [rounded, rounded, rounded];
}

/** The original paints its grass as yellow as mustard. Only how bright it is counts. */
function greener(average: Vector3): Vector3 {
  return scale(MEADOW, brightnessOf(average) / brightnessOf(MEADOW));
}

function brightnessOf(color: Vector3): number {
  return dot(color, [0.21, 0.72, 0.07]);
}

function tintOf(average: Vector3): Vector3 {
  const grey = brightnessOf(average);
  const calm = average.map(part => part + (grey - part) * CALMER) as Vector3;
  const bright = scale(calm, BRIGHTER);
  const inReach = scale(bright, Math.min(1, BRIGHTEST / Math.max(...bright)));
  return inReach.map(part => Math.round(part / STEP) * STEP) as Vector3;
}
