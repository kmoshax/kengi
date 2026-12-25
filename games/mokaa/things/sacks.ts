// Sacks that lie on each other: walls of sandbags, and flour.
import type { Look } from "../../../engine/scene/authoring/shapes.ts";
import { lying, placed, Thing, type Frame } from "../../../engine/scene/authoring/thing.ts";
import { add, length, scale, subtract, unit, type Vector2, type Vector3 } from "../../../engine/scene/authoring/vectors.ts";

/** Width, height and length. */
type Size = [number, number, number];

const SANDBAG: Size = [0.3, 0.165, 0.5];

/** Filled, flat where it lies, and pinched at both ends. It is long ahead, and the frame is at its middle. */
function sack(thing: Thing, frame: Frame, [wide, high, long]: Size, look: Look, dye: number): void {
  const [around, along] = [10, 7];
  const waves = Array.from({ length: 4 }, (): Vector3 => [Math.round(thing.between(1, 4)), thing.between(3, 9), thing.between(0, 6)]);
  const lines = Array.from({ length: around + 1 }, (_, line) => {
    const angle = (-2 * Math.PI * (line % around)) / around;
    return Array.from({ length: along + 1 }, (_, step): Vector3 => {
      const share = (2 * step) / along - 1;
      const full = Math.max(0, 1 - share ** 6) ** 0.5;
      const fold = waves.reduce((sum, [a, b, c]) => sum + Math.sin(a * angle + b * share + c), 0) * 0.012;
      const flat = (value: number) => Math.sign(value) * Math.abs(value) ** 0.7;
      const x = (flat(Math.cos(angle)) * wide * (0.62 + 0.38 * full + fold)) / 2;
      const y = (flat(Math.sin(angle)) * high * (0.1 + 0.9 * full + fold)) / 2;
      return placed(frame, [x, y, (share * long) / 2]);
    });
  });
  thing.sheet(lines, look, (line, step) => [(line / around) * 2 * (wide + high), (step / along) * long], dye);
}

/** Where a wall of sandbags goes, and how high it is there as a share of all of it. */
export interface Course {
  path: Vector2[];
  heightAt(share: number): number;
}

/** Two sacks deep and `high`. Each layer covers the gaps of the one below. */
export function sandbags({ path, heightAt }: Course, high: number, look: Look, seed: number): Thing {
  const thing = new Thing(seed);
  const places = path.map(([x, z]): Vector3 => [x, 0, z]);
  const long = places.slice(1).reduce((sum, place, i) => sum + length(subtract(place, places[i]!)), 0);
  const layers = Math.round(high / (SANDBAG[1] * 0.82));
  const step = (high - SANDBAG[1]) / (layers - 1);
  const count = Math.round(long / (SANDBAG[2] * 0.93));

  for (let layer = 0; layer < layers; layer++) {
    const isShifted = layer % 2 === 1;
    for (let i = 0; i < count + (isShifted ? 1 : 0); i++) {
      const wanted = (i + (isShifted ? 0 : 0.5)) / count;
      if ((layer + 0.6) / layers > heightAt(wanted)) continue;
      const isEnd = isShifted && (i === 0 || i === count);
      const sackLong = SANDBAG[2] * (isEnd ? 0.6 : 1);
      const far = Math.min(Math.max(wanted * long, sackLong / 2), long - sackLong / 2);
      const [at, ahead] = alongPath(places, far);
      const right = unit([-ahead[2], 0, ahead[0]]);
      for (const side of [-1, 1]) {
        const out = side * (0.175 - 0.006 * layer) + thing.between(-0.012, 0.012);
        const middle = add(add(at, scale(right, out)), [0, SANDBAG[1] / 2 + layer * step, 0]);
        const turned = unit(add(ahead, scale(right, thing.between(-0.09, 0.09))));
        const up = unit(add([0, 1, 0], scale(right, thing.between(-0.05, 0.05))));
        const size: Size = [SANDBAG[0] * thing.between(0.98, 1.1), SANDBAG[1], sackLong * thing.between(0.96, 1.02)];
        sack(thing, lying(middle, up, turned), size, look, thing.between(0.62, 0.95));
      }
    }
  }
  thing.darken(([, y]) => 1 - 0.35 * Math.max(0, 1 - y / 0.25));
  return thing;
}

function alongPath(places: Vector3[], far: number): [Vector3, Vector3] {
  let left = far;
  for (let i = 1; i < places.length; i++) {
    const way = subtract(places[i]!, places[i - 1]!);
    const long = length(way);
    if (left <= long || i === places.length - 1) return [add(places[i - 1]!, scale(way, left / long)), unit(way)];
    left -= long;
  }
  throw new Error("a path needs two places");
}

/** Part of a circle around zero, from one angle to another in degrees. 0 is to the right, and 90 is ahead. */
export function arcPath(radius: number, from: number, to: number, [x, z]: Vector2): Vector2[] {
  const steps = 14;
  return Array.from({ length: steps + 1 }, (_, step) => {
    const angle = ((from + ((to - from) * step) / steps) * Math.PI) / 180;
    return [x + radius * Math.cos(angle), z - radius * Math.sin(angle)];
  });
}

/** So many sacks of flour on top of each other. */
export function flour(count: number, look: Look, seed: number): Thing {
  const thing = new Thing(seed);
  const size: Size = [0.36, 0.13, 0.52];
  for (let i = 0; i < count; i++) {
    const turn = thing.between(-0.22, 0.22);
    const frame = lying([thing.between(-0.02, 0.02), size[1] * (0.5 + 0.84 * i), 0], [0, 1, 0], [Math.sin(turn), 0, -Math.cos(turn)]);
    sack(thing, frame, size, look, thing.between(0.8, 1));
  }
  return thing;
}
