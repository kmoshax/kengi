#!/usr/bin/env bun
// Measures the average colour of every surface in the original levels, and notes what the original says that it is made of:
//   bun games/mokaa/tools/colours.ts <game folder> <out.json> <level.bsp>...
// Our own materials are dyed with it. Of the original pictures nothing else is kept.
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { basename, join } from "node:path";
import { $ } from "bun";
import type { Vector3 } from "../../../engine/scene/authoring/vectors.ts";
import { readBsp } from "./bsp.ts";
import { Packs, plain } from "./packs.ts";
import { readScripts } from "./scripts.ts";
import { shapeOf } from "./shape.ts";

/** By the name of a surface. */
export type Colours = Record<string, Known>;

export interface Known {
  color: Vector3;
  flags: number;
  /** Our own light does what such a surface pretends. */
  onlyShines?: true;
}

const PICTURES_AT_ONCE = 32;
const ENDINGS = ["dds", "tga", "jpg"];

if (import.meta.main) {
  const [game, output, ...levels] = process.argv.slice(2);
  if (!game || !output || !levels.length) {
    console.error("bun games/mokaa/tools/colours.ts <game folder> <out.json> <level.bsp>...");
    process.exit(2);
  }
  await measure(await Packs.open(game), output, levels);
}

async function measure(packs: Packs, output: string, levels: string[]): Promise<void> {
  const scripts = await readScripts(packs);
  const wanted = new Map<string, string>();
  const missing: string[] = [];
  for (const surface of await surfacesOf(packs, levels)) {
    const name = (scripts.get(surface)?.picture ?? surface).replace(/\.\w+$/, "");
    const picture = ENDINGS.map(ending => `${name}.${ending}`).find(path => packs.has(path));
    if (picture) wanted.set(surface, picture);
    else missing.push(surface);
  }

  const averages = await averagesOf(packs, [...new Set(wanted.values())]);
  const colours: Colours = {};
  for (const surface of [...wanted.keys()].sort()) {
    const script = scripts.get(surface);
    colours[surface] = {
      color: averages.get(wanted.get(surface)!)!,
      flags: script?.flags ?? 0,
      ...(script?.onlyShines && { onlyShines: true }),
    };
  }
  await Bun.write(output, JSON.stringify(colours, null, 1));
  console.log(`${output}: ${wanted.size} colours, ${missing.length} surfaces without a picture: ${missing.slice(0, 8).join(", ")}`);
}

/** Those of the levels, and of what stands around in them. */
async function surfacesOf(packs: Packs, levels: string[]): Promise<Set<string>> {
  const surfaces = new Set<string>();
  const models = new Set<string>();
  for (const path of levels) {
    const level = readBsp(await Bun.file(path).arrayBuffer());
    for (const { name } of level.shaders) surfaces.add(plain(name));
    for (const { model } of level.props) models.add(plain(model));
  }
  for (const model of models) {
    const shape = await shapeOf(packs, model);
    for (const { shader } of shape?.surfaces ?? []) if (shader) surfaces.add(shader);
  }
  return surfaces;
}

async function averagesOf(packs: Packs, pictures: string[]): Promise<Map<string, Vector3>> {
  const folder = await mkdtemp(join(tmpdir(), "colours-"));
  const averages = new Map<string, Vector3>();
  try {
    for (let first = 0; first < pictures.length; first += PICTURES_AT_ONCE) {
      const some = pictures.slice(first, first + PICTURES_AT_ONCE);
      const files = some.map((picture, i) => join(folder, `${i}-${basename(picture)}`));
      await Promise.all(some.map(async (picture, i) => Bun.write(files[i]!, await packs.bytes(picture))));
      (await averagesOfFiles(files)).forEach((average, i) => averages.set(some[i]!, average));
      await Promise.all(files.map(file => rm(file)));
    }
    return averages;
  } finally {
    await rm(folder, { recursive: true });
  }
}

/** Added up as light and not as numbers in a file. What is clear counts for nothing. */
async function averagesOfFiles(files: string[]): Promise<Vector3[]> {
  const format = "%[fx:s.r] %[fx:s.g] %[fx:s.b]\n";
  const lines = await $`magick ${files} -colorspace RGB -scale 1x1! -format ${format} info:`.text();
  const averages = lines
    .trim()
    .split("\n")
    .map(line => line.split(" ").map(Number) as Vector3);
  if (averages.length !== files.length) throw new Error(`${files.length} pictures, but ${averages.length} averages`);
  return averages;
}
