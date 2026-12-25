// The grenade of the allies: a body of iron cut into squares, with a lever along its side.
import { Level, look } from "../../../engine/scene/authoring/shapes.ts";
import type { Vector2, Vector3 } from "../../../engine/scene/authoring/vectors.ts";

const olive = look("metal", 0.075, 0.08, 0.042);
const steel = look("steel", 0.3, 0.29, 0.26);

const RINGS = 5;
const COLUMNS = 8;
const HALF = 0.038;
const WIDE = 0.029;

const grenade = new Level();
grenade.turned([0, 0, HALF], [0, 0, -1], outline(WIDE - 0.0035, 0), olive);
for (let ring = 0; ring < RINGS; ring++) {
  const [from, to] = [0.12 + (ring / RINGS) * 0.76, 0.12 + ((ring + 1) / RINGS) * 0.76];
  const middle = (from + to) / 2;
  for (let column = 0; column < COLUMNS; column++) square(middle, to - from, (column / COLUMNS) * 2 * Math.PI);
}
grenade.turned(
  [0, 0, -HALF + 0.004],
  [0, 0, -1],
  [
    [0, 0.0115],
    [0.012, 0.0115],
    [0.014, 0.0085],
    [0.022, 0.0085],
    [0.022, 0],
  ],
  steel,
);
block([-0.006, 0.006, -HALF - 0.02], [0.006, 0.0175, -HALF - 0.012]);
block([-0.006, 0.0165, -HALF - 0.02], [0.006, 0.019, -HALF + 0.012]);
block([-0.006, 0.0295, -HALF + 0.01], [0.006, 0.032, 0.026]);
block([-0.006, 0.0165, -HALF + 0.01], [0.006, 0.032, -HALF + 0.0125]);

await grenade.write(process.argv[2]!);

/** How wide it is at a part of its length. */
function wideAt(part: number): number {
  return Math.sqrt(Math.max(0, 1 - Math.pow(Math.abs(part * 2 - 1), 2.6)));
}

function outline(wide: number, end: number): Vector2[] {
  const steps = 14;
  return Array.from({ length: steps + 1 }, (_, i): Vector2 => [
    (i / steps) * HALF * 2,
    i === 0 || i === steps ? end : wideAt(i / steps) * wide,
  ]);
}

/** One piece of the shell, with a groove around it. */
function square(middle: number, long: number, angle: number): void {
  const away = wideAt(middle) * WIDE - 0.002;
  const half = Math.tan(Math.PI / COLUMNS) * away * 0.84;
  const at: Vector3 = [Math.cos(angle) * away, Math.sin(angle) * away, HALF - middle * HALF * 2];
  grenade.turned(
    at,
    [Math.cos(angle), Math.sin(angle), 0],
    [
      [-0.003, half * 1.1],
      [0.0012, half * 1.05],
      [0.0024, half * 0.8],
      [0.0024, 0],
    ],
    olive,
  );
}

function block(from: Vector3, to: Vector3): void {
  grenade.block(from, to, steel, true);
}
