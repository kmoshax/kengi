#!/usr/bin/env bun
// Makes painted materials of the pictures in the original, which our scans lie under:
//   bun games/mokaa/tools/paint.ts <game folder> <folder of materials> <out.json> <level.bsp>...
// Whatever it writes belongs into local/.
import { mkdir, mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { basename, join } from "node:path";
import { $ } from "bun";
import { cross, subtract, type Vector3 } from "../../../engine/scene/authoring/vectors.ts";
import { readBsp } from "./bsp.ts";
import type { Point } from "./cells.ts";
import { underPicture, type Under } from "./materials.ts";
import { Packs, plain } from "./packs.ts";
import { panesOf, type Grey } from "./panes.ts";
import { readScripts, type Script } from "./scripts.ts";
import { shapeOf } from "./shape.ts";
import { takeOutTwigs } from "./snow.ts";

/** By the name of a surface. */
export type Paintings = Record<string, Painting>;

export interface Painting {
  /** A folder of materials. */
  name: string;
  wide: number;
  /** One of `Stuff` in engine/physics/physics.zig. */
  stuff: string;
  /** One looks through a pane in the holes of its picture. */
  hasPane?: true;
}

/** How large a surface is, and how many pictures lie on it. */
interface Laid {
  metres: number;
  pictures: number;
}

interface Wanted {
  surface: string;
  script: Script | undefined;
  /** In the packs. */
  picture: string;
  under: Under;
  wide: number;
}

/** People are 94 units tall there and 1.8 m here. */
const METRES = 1.8 / 94;
const NOT_DRAWN = 0x84;
const FLAT_SURFACE = 1;
const ENDINGS = ["dds", "tga", "jpg"];
const AT_ONCE = 12;
/** Small pictures are made larger, so that the edges of panes and frames become as sharp as a pixel of a larger one. */
const PIXELS = 512;
/** Packing wants whole squares, also of the first smaller sizes. */
const SQUARES = 16;
/** With so many pixels for each metre a picture is as sharp as what our scans lie under it for. With `COARSE` of them, cracks and the
 * joints of bricks are a few soft pixels wide, and look worse than nothing. */
const SHARP = 130;
const COARSE = 70;
/** What is narrower than so many pixels is taken out of a coarse picture. Edges of whatever is wider stay as they are. */
const NARROW = 5;
/** Without their small parts these would be nothing. */
const HAS_PATTERN = /interiorwall|wlppr|w(all)?paper|floral|tudor|nro?mndy|remgn|advert|sign|poster|facade/;
/** How far patches go towards the average, in hundredths, and how far those of the coarsest pictures do, which look like clouds. */
const NEARER = 60;
const NEARER_WHEN_COARSE = 40;
/** No paper is as black as it is painted. */
const IS_PAPER = /interiorwall|wlppr|w(all)?paper|floral/;
/** Windows in a wall stay as they are, with so many metres around them. */
const AROUND_WINDOWS = 0.3;
/** Painted pictures are more colourful than what they show. */
const COLOURFUL = 65;
const LEFT_OUT = /treeline|sky|nazi/;
/** Other things only have a sheen. */
const HAS_GLASS = /win(?!ter|d_|tr|nt)|glass|door1simpl/;
/** So much light is behind a window that is lit. */
const SHINING = 1.6;

if (import.meta.main) {
  const [game, materials, output, ...levels] = process.argv.slice(2);
  if (!game || !materials || !output || !levels.length) {
    console.error("bun games/mokaa/tools/paint.ts <game folder> <folder of materials> <out.json> <level.bsp>...");
    process.exit(2);
  }
  await takeOutTwigs(materials);
  await paintAll(await Packs.open(game), materials, output, levels);
}

async function paintAll(packs: Packs, materials: string, output: string, levels: string[]): Promise<void> {
  const wanted = await wantedOf(packs, levels);
  const names = new Set(wanted.map(({ surface }) => nameFor(surface)));
  if (names.size < wanted.length) throw new Error("two surfaces would have the same folder");

  const paintings: Paintings = {};
  const temporary = await mkdtemp(join(tmpdir(), "paint-"));
  try {
    for (let first = 0; first < wanted.length; first += AT_ONCE) {
      const some = wanted.slice(first, first + AT_ONCE);
      const painted = await Promise.all(some.map(one => paint(packs, materials, temporary, one)));
      some.forEach(({ surface }, i) => (paintings[surface] = painted[i]!));
    }
  } finally {
    await rm(temporary, { recursive: true });
  }
  await Bun.write(output, JSON.stringify(paintings, null, 1));
  console.log(`${output}: ${wanted.length} painted materials`);
}

async function wantedOf(packs: Packs, levels: string[]): Promise<Wanted[]> {
  const scripts = await readScripts(packs);
  const wanted: Wanted[] = [];
  for (const [surface, { flags, laid }] of [...(await surfacesOf(packs, levels))].sort(([a], [b]) => (a < b ? -1 : 1))) {
    const script = scripts.get(surface);
    if (script?.onlyShines || LEFT_OUT.test(surface)) continue;

    const name = (script?.picture ?? surface).replace(/\.\w+$/, "");
    const picture = ENDINGS.map(ending => `${name}.${ending}`).find(path => packs.has(path));
    const under = underPicture(surface, flags || (script?.flags ?? 0), script?.clear !== undefined);
    if (picture && under) wanted.push({ surface, script, picture, under, wide: wideOf(laid) });
  }
  return wanted;
}

function wideOf({ metres, pictures }: Laid): number {
  const usual = 1.5;
  return pictures > 0 ? Math.round(Math.min(Math.max(Math.sqrt(metres / pictures), 0.1), 20) * 100) / 100 : usual;
}

/** Those of the levels, and of what stands around in them. */
async function surfacesOf(packs: Packs, levels: string[]): Promise<Map<string, { flags: number; laid: Laid }>> {
  const surfaces = new Map<string, { flags: number; laid: Laid }>();
  const models = new Map<string, number>();
  const known = (name: string, flags: number) => {
    if (!surfaces.has(name)) surfaces.set(name, { flags, laid: { metres: 0, pictures: 0 } });
    return surfaces.get(name)!.laid;
  };

  for (const path of levels) {
    const level = readBsp(await Bun.file(path).arrayBuffer());
    for (const { model, scale } of level.props) models.set(plain(model), scale);
    for (const surface of level.surfaces) {
      const { name, flags } = level.shaders[surface.shader]!;
      if (flags & NOT_DRAWN) continue;
      const laid = known(plain(name), flags);
      if (surface.kind !== FLAT_SURFACE) continue;
      const points = level.vertices.slice(surface.firstVertex, surface.firstVertex + surface.vertices);
      measure(laid, points, level.indices.slice(surface.firstIndex, surface.firstIndex + surface.indices), METRES);
    }
  }
  for (const [model, scale] of models) {
    const shape = await shapeOf(packs, model);
    for (const { shader, points, indices } of shape?.surfaces ?? []) if (shader) measure(known(shader, 0), points, indices, METRES * scale);
  }
  return surfaces;
}

function measure(laid: Laid, points: Point[], indices: number[], unit: number): void {
  for (let i = 0; i < indices.length; i += 3) {
    const [a, b, c] = indices.slice(i, i + 3).map(index => points[index]!) as [Point, Point, Point];
    laid.metres += (Math.hypot(...cross(subtract(b.position, a.position), subtract(c.position, a.position))) / 2) * unit * unit;
    const [right, down] = [0, 1].map(axis => [b.uv[axis]! - a.uv[axis]!, c.uv[axis]! - a.uv[axis]!]) as [Pair, Pair];
    laid.pictures += Math.abs(right[0] * down[1] - right[1] * down[0]) / 2;
  }
}

type Pair = [number, number];

/** Of a folder. The end of a long name says more than its beginning. */
function nameFor(surface: string): string {
  return `mohaa_${surface.replaceAll(/[^a-z0-9]+/g, "_").slice(-41)}`;
}

async function paint(packs: Packs, materials: string, temporary: string, wanted: Wanted): Promise<Painting> {
  const { surface, script, wide } = wanted;
  const { scan, takes } = wanted.under;
  const name = nameFor(surface);
  const folder = join(materials, name);
  await rm(folder, { recursive: true, force: true });
  await mkdir(folder, { recursive: true });

  const picture = await unpacked(packs, temporary, wanted.picture);
  const size = await sizeFor(picture);
  const color = join(folder, "color.png");
  await $`magick ${picture} -alpha off -filter Mitchell -resize ${size} -modulate 100,${COLOURFUL} -depth 8 ${color}`;

  const isLit = await paintPanes(packs, temporary, wanted, picture, size, folder);
  if (IS_PAPER.test(surface)) await $`magick ${color} +level 14%,84% -depth 8 ${color}`;
  const isWall = takes === "all" && scan.stuff === "stone" && surface.startsWith("textures/") && !HAS_PATTERN.test(surface);
  if (isWall && (!script?.clear || script.clear === "mirror")) await withoutNarrow(color, wide, size, picture);
  if (takes === "patches") await onlyPatches(color, size, picture);
  const seams = scan.stuff === "wood" ? 0.006 : 0;
  await Bun.write(
    join(folder, "about.json"),
    JSON.stringify({ wide, over: scan.name, ...(seams && { seams }), ...(isLit && { shining: SHINING }) }),
  );
  return { name, wide, stuff: scan.stuff, ...(script?.clear === "pane" && { hasPane: true }) };
}

/** Writes where nothing is, or where glass is. Tells whether there is light behind it. */
async function paintPanes(
  packs: Packs,
  temporary: string,
  { surface, script }: Wanted,
  picture: string,
  size: string,
  folder: string,
): Promise<boolean> {
  const glow = script?.glow && ENDINGS.map(ending => script.glow!.replace(/\.\w+$/, `.${ending}`)).find(path => packs.has(path));
  const glass = join(folder, "glass.png");
  if (glow) {
    const light = await unpacked(packs, temporary, glow);
    await $`magick ${light} -alpha off -colorspace Gray -filter Mitchell -resize ${size} -level 8%,30% -depth 8 ${glass}`;
    return true;
  }
  const hasGlass = HAS_GLASS.test(surface);
  if (script?.clear === "mirror" && hasGlass) {
    const calm = $`magick ${picture} -alpha extract -statistic Median 3x3 -filter Mitchell -resize ${size} -depth 8 png:-`;
    await $`magick - -negate -level 8%,24% -depth 8 ${glass} < ${Buffer.from(await calm.arrayBuffer())}`;
  } else if (script?.clear && script.clear !== "mirror" && (await hasHoles(picture))) {
    await $`magick ${picture} -alpha extract -filter Mitchell -resize ${size} -level 35%,65% -depth 8 ${join(folder, "cover.png")}`;
  } else if (hasGlass) {
    const panes = panesOf(await greyOf(join(folder, "color.png")));
    if (panes) await $`magick -size ${panes.width}x${panes.height} -depth 8 gray:- ${glass} < ${Buffer.from(panes.values)}`;
  }
  return false;
}

/** Many scripts allow holes where the picture has none. */
async function hasHoles(picture: string): Promise<boolean> {
  return Number(await $`magick ${picture} -alpha extract -format ${"%[fx:minima]"} info:`.text()) < 0.5;
}

/** Keeps only the large patches of a coarse picture, because the scan beneath it says everything small better. */
async function withoutNarrow(color: string, wide: number, size: string, original: string): Promise<void> {
  const [width] = await sidesOf(original);
  const share = Math.min(1, (SHARP - width / wide) / (SHARP - COARSE));
  const narrow = Math.round(NARROW * share);
  if (narrow <= 0) return;

  const side = 2 * narrow + 1;
  const median = ["-alpha", "off", "-statistic", "Median", `${side}x${side}`];
  const nearer = nearerToAverage(await sidesOf(original), NEARER_WHEN_COARSE * share);
  const calm = $`magick ${original} ${median} ${nearer} -filter Mitchell -resize ${size} -modulate 100,${COLOURFUL} -depth 8 png:-`;
  const patches = Buffer.from(await calm.arrayBuffer());
  const glass = color.replace(/color\.png$/, "glass.png");
  if (!(await Bun.file(glass).exists())) return void (await Bun.write(color, patches));

  const around = Math.round((AROUND_WINDOWS / wide) * (await sidesOf(color))[0]);
  const windows = ["(", glass, "-morphology", "Dilate", `Square:${around}`, "-blur", "0x3", ")"];
  await $`magick - ${color} ${windows} -composite -depth 8 ${color} < ${patches}`;
}

/** Neither stones nor joints remain. The patches are brought nearer to the average, or one would see how they repeat along a wall. */
async function onlyPatches(color: string, size: string, original: string): Promise<void> {
  const [width, height] = await sidesOf(original);
  const side = 2 * Math.round(width / 25) + 1;
  const calm = ["-virtual-pixel", "tile", "-statistic", "Median", `${side}x${side}`, "-blur", `0x${width / 64}`];
  const patches = [...calm, ...nearerToAverage([width, height], NEARER)];
  await $`magick ${original} -alpha off ${patches} -filter Mitchell -resize ${size} -modulate 100,${COLOURFUL} -depth 8 ${color}`;
}

function nearerToAverage([width, height]: Pair, hundredths: number): string[] {
  const average = ["(", "+clone", "-scale", "1x1!", "-scale", `${width}x${height}!`, ")"];
  return [...average, "-compose", "blend", "-define", `compose:args=${Math.round(hundredths)}`, "-composite"];
}

async function sidesOf(picture: string): Promise<Pair> {
  return (await $`magick identify -format ${"%w %h"} ${picture}`.text()).split(" ").map(Number) as Pair;
}

async function unpacked(packs: Packs, temporary: string, picture: string): Promise<string> {
  const path = join(temporary, `${crypto.randomUUID()}-${basename(picture)}`);
  await Bun.write(path, await packs.bytes(picture));
  return path;
}

async function sizeFor(picture: string): Promise<string> {
  const [width, height] = await sidesOf(picture);
  const larger = Math.max(1, PIXELS / Math.max(width, height));
  const whole = (side: number) => Math.max(1, Math.round((side * larger) / SQUARES)) * SQUARES;
  return `${whole(width)}x${whole(height)}!`;
}

async function greyOf(picture: string): Promise<Grey> {
  const [width, height] = await sidesOf(picture);
  return { width, height, values: new Uint8Array(await $`magick ${picture} -colorspace Gray -depth 8 gray:-`.arrayBuffer()) };
}
