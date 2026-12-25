#!/usr/bin/env bun
// Measures the average colour of every surface in the original levels:
//   bun games/shooter/tools/colours.ts <game folder> <out.json> <level.bsp>...
// Our own materials are dyed with it. Of the original pictures nothing else is kept.
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { $, Glob } from "bun";
import type { Vector3 } from "../../../engine/scene/authoring/vectors.ts";
import { readBsp } from "./bsp.ts";

export type Colours = Record<string, Vector3>;

/** A file in one of the packs of the game. */
interface Packed {
  pack: string;
  path: string;
}

const SCRIPTS = "scripts/*.shader";
const PICTURES_AT_ONCE = 32;

if (import.meta.main) {
  const [game, output, ...levels] = process.argv.slice(2);
  if (!game || !output || !levels.length) {
    console.error("bun games/shooter/tools/colours.ts <game folder> <out.json> <level.bsp>...");
    process.exit(2);
  }
  await measure(game, output, levels);
}

async function measure(game: string, output: string, levels: string[]): Promise<void> {
  const packs = [...new Glob("main*/*.pk3").scanSync(game)].map(name => join(game, name)).sort();
  const files = await filesIn(packs);
  const pictures = await picturesOfSurfaces(packs);

  const wanted = new Map<string, Packed>();
  const missing: string[] = [];
  for (const surface of await surfacesOf(levels)) {
    const file = files.get(withoutEnding(pictures.get(surface) ?? surface));
    if (file) wanted.set(surface, file);
    else missing.push(surface);
  }

  const colours = await averagesOf(wanted);
  await Bun.write(output, JSON.stringify(colours, null, 1));
  console.log(`${output}: ${Object.keys(colours).length} colours, ${missing.length} surfaces without a picture: ${missing.slice(0, 8).join(", ")}`);
}

async function surfacesOf(levels: string[]): Promise<Set<string>> {
  const names = new Set<string>();
  for (const level of levels) {
    const { shaders } = readBsp(await Bun.file(level).arrayBuffer());
    for (const { name } of shaders) names.add(name.toLowerCase());
  }
  return names;
}

/** Every picture by its name without ending. A later pack replaces what an earlier one had. */
async function filesIn(packs: string[]): Promise<Map<string, Packed>> {
  const files = new Map<string, Packed>();
  for (const pack of packs) {
    const paths = (await $`unzip -Z1 ${pack}`.text()).split("\n");
    for (const path of paths) if (/\.(tga|jpg|dds)$/i.test(path)) files.set(withoutEnding(path), { pack, path });
  }
  return files;
}

/** Some surfaces are described in a script, which names their picture. */
async function picturesOfSurfaces(packs: string[]): Promise<Map<string, string>> {
  const pictures = new Map<string, string>();
  for (const pack of packs) {
    const scripts = await $`unzip -Cp ${pack} ${SCRIPTS}`.nothrow().quiet().text();
    let surface = "";
    for (const line of scripts.split("\n")) {
      const [first = "", second = "", third = ""] = line.trim().toLowerCase().split(/\s+/);
      if (first.startsWith("textures/")) surface = first;
      const picture = first === "animmap" ? third : second;
      const isFirst = pictures.get(surface) === undefined;
      if (/^(map|clampmap|animmap)$/.test(first) && picture.startsWith("textures/") && isFirst) pictures.set(surface, picture);
    }
  }
  return pictures;
}

async function averagesOf(wanted: Map<string, Packed>): Promise<Colours> {
  const folder = await mkdtemp(join(tmpdir(), "colours-"));
  try {
    for (const [pack, files] of Map.groupBy(wanted.values(), file => file.pack)) {
      await $`unzip -qo ${pack} ${[...new Set(files.map(file => file.path))]} -d ${folder}`;
    }

    const colours: Colours = {};
    const surfaces = [...wanted.keys()].sort();
    for (let first = 0; first < surfaces.length; first += PICTURES_AT_ONCE) {
      const some = surfaces.slice(first, first + PICTURES_AT_ONCE);
      const averages = await averagesOfPictures(some.map(surface => join(folder, wanted.get(surface)!.path)));
      some.forEach((surface, i) => (colours[surface] = averages[i]!));
    }
    return colours;
  } finally {
    await rm(folder, { recursive: true });
  }
}

/** Added up as light and not as numbers in a file. What is clear counts for nothing. */
async function averagesOfPictures(paths: string[]): Promise<Vector3[]> {
  const format = "%[fx:s.r] %[fx:s.g] %[fx:s.b]\n";
  const lines = await $`magick ${paths} -colorspace RGB -scale 1x1! -format ${format} info:`.text();
  const averages = lines.trim().split("\n").map(line => line.split(" ").map(Number) as Vector3);
  if (averages.length !== paths.length) throw new Error(`${paths.length} pictures, but ${averages.length} averages`);
  return averages;
}

function withoutEnding(path: string): string {
  return path.toLowerCase().replace(/\.\w+$/, "");
}
