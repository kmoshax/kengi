// A bulb of clear glass in its socket, lit. It hangs from a wire above it.
import { lying, Thing } from "../../../engine/scene/authoring/thing.ts";
import type { Vector2 } from "../../../engine/scene/authoring/vectors.ts";
import { BRASS, LIT_GLASS } from "./looks.ts";

/** Zero is where the light comes from. */
export function bulb(): Thing {
  const thing = new Thing();
  const up = lying([0, 0, 0], [0, 0, 1], [0, 1, 0]);

  const round: Vector2[] = Array.from({ length: 9 }, (_, step) => {
    const angle = Math.PI * (-0.5 + (step / 8) * 0.8);
    return [0.036 * Math.cos(angle), 0.036 * Math.sin(angle)];
  });
  thing.turned([...round, [0.0165, 0.045], [0.0135, 0.055]], up, LIT_GLASS, { around: 20 });

  const thread = Array.from({ length: 5 }, (_, i): Vector2[] => [[0.0142, 0.056 + i * 0.004], [0.0128, 0.058 + i * 0.004]]).flat();
  thing.turned([[0.0125, 0.052], ...thread], up, BRASS, { around: 16 });
  const socket: Vector2[] = [[0.017, 0.074], [0.0205, 0.077], [0.0205, 0.108], [0.013, 0.12], [0.006, 0.126], [0.004, 0.135]];
  thing.turned(socket, up, BRASS, { around: 18, dye: 0.55 });
  return thing;
}
