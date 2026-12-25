// Chooses one of our own materials for a surface of the original level, never the original picture.
import type { Vector3 } from "../../../engine/scene/authoring/vectors.ts";

export interface Material {
  /** One of `Surface` in engine/shaders/layout.zig. */
  kind: string;
  tint: Vector3;
  /** Its picture shows one whole thing, so it keeps how it was fitted. */
  fitted: boolean;
}

const WOOD = 0x4000;
const METAL = 0x8000;
const DIRT = 0x20000;
const GRAVEL_OR_SAND = 0x1800000;

export function materialOf(shader: string, flags: number): Material {
  const name = shader.split("/").at(-1)!;
  const is = (pattern: RegExp) => pattern.test(name);
  const material = (kind: string, tint: Vector3): Material => ({ kind, tint, fitted: false });
  const fitted = (kind: string, tint: Vector3): Material => ({ kind, tint, fitted: true });

  if (is(/fence/)) return fitted("netting", [0.5, 0.5, 0.48]);
  if (is(/crate|^cr1_/)) return fitted("framed", is(/reinforced/) ? [0.36, 0.38, 0.26] : [0.62, 0.47, 0.3]);
  if (is(/door|gate/)) return fitted("boards", is(/bunker/) ? [0.32, 0.36, 0.34] : [0.36, 0.24, 0.16]);
  if (is(/^black_/)) return fitted("ribbed", [0.42, 0.16, 0.1]);

  if (is(/brick/)) return material("brick", [0.55, 0.32, 0.24]);
  if (is(/floor|plank|wood|trm/) && flags & WOOD) return material("planks", is(/drk|cabinet/) ? [0.26, 0.17, 0.11] : [0.45, 0.33, 0.22]);
  if (is(/tudor.*w_|flatw/)) return material("plaster", [0.72, 0.72, 0.7]);
  if (is(/argento/)) return material("plaster", [0.66, 0.6, 0.48]);
  if (is(/fltwall/)) return material("plaster", [0.55, 0.57, 0.5]);
  if (is(/tudor|grand/)) return material("plaster", [0.74, 0.66, 0.52]);
  if (is(/conc|bunk/)) return material("concrete", is(/ceiling|roof/) ? [0.42, 0.43, 0.42] : [0.55, 0.54, 0.5]);

  if (flags & METAL) return material("metal", is(/pipe/) ? [0.34, 0.22, 0.16] : [0.4, 0.42, 0.42]);
  if (flags & WOOD) return material("planks", [0.45, 0.33, 0.22]);
  if (flags & DIRT) return material("soil", [0.4, 0.32, 0.23]);
  if (flags & GRAVEL_OR_SAND) return material("gravel", [0.46, 0.42, 0.36]);
  return material("concrete", [0.52, 0.5, 0.46]);
}
