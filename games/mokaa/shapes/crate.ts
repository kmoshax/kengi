// A box of planks in a frame of darker ones, held together at its corners by iron.
import { Level, look, type Look } from "../../../engine/scene/authoring/shapes.ts";
import type { Vector3 } from "../../../engine/scene/authoring/vectors.ts";

const planks = look("planks", 0.36, 0.24, 0.13);
const frame = look("planks", 0.2, 0.125, 0.065);
const iron = look("metal", 0.2, 0.17, 0.15);

const HALF = 0.4;
const FRAME = 0.075;
const SIDE = HALF - 0.022;
const PLATE = 0.11;

const crate = new Level();
block([-SIDE, -SIDE, -SIDE], [SIDE, SIDE, SIDE], planks);

const low = -HALF;
const high = HALF;
for (const [a, b] of [
  [low, low],
  [low, high - FRAME],
  [high - FRAME, low],
  [high - FRAME, high - FRAME],
] as const) {
  block([a, low, b], [a + FRAME, high, b + FRAME], frame);
  block([low + FRAME, a, b], [high - FRAME, a + FRAME, b + FRAME], frame);
  block([a, b, low + FRAME], [a + FRAME, b + FRAME, high - FRAME], frame);
}

const THIN = 0.004;
for (const x of [-1, 1]) {
  for (const y of [-1, 1]) {
    for (const z of [-1, 1]) {
      const outer: Vector3 = [x * (HALF + THIN), y * (HALF + THIN), z * (HALF + THIN)];
      const inner = (long: number): Vector3 => [x * (HALF - PLATE), y * (HALF - long), z * (HALF - PLATE)];
      block(outer, inner(FRAME * 0.6), iron);
    }
  }
}

await crate.write(process.argv[2]!);

/** Nobody bumps into what a shape is made of. */
function block(from: Vector3, to: Vector3, of: Look): void {
  crate.block(from, to, of, true);
}
