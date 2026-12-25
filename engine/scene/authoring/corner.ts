import type { Row } from "./pack.ts";
import type { Vector2, Vector3 } from "./vectors.ts";

/** A corner of something that does not move by itself. Its material is as bright there as `dye` says, from 0 to 1. */
export function corner(position: Vector3, normal: Vector3, uv: Vector2, dye = 1): Row {
  const byte = Math.round(255 * Math.min(Math.max(dye, 0), 1));
  return { position, normal, uv, color: (0xff000000 | (byte * 0x10101)) >>> 0, joints: [0, 0, 0, 0], weights: [255, 0, 0, 0], open: 0 };
}

/** Lays a picture over walls and floors so that it repeats every metre of the world. */
export function repeatingUv(position: Vector3, normal: Vector3): Vector2 {
  const [x, y, z] = position;
  if (Math.abs(normal[1]) > 0.7) return [x, z];
  if (Math.abs(normal[0]) > Math.abs(normal[2])) return [z, -y];
  return [x, -y];
}
