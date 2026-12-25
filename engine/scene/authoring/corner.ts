import type { Row } from "./pack.ts";
import type { Vector2, Vector3 } from "./vectors.ts";

/** A corner of something that does not move by itself. */
export function corner(position: Vector3, normal: Vector3, uv: Vector2): Row {
  return { position, normal, uv, open: 0, color: 0xffffffff, joints: [0, 0, 0, 0], weights: [255, 0, 0, 0] };
}

/** Lays a picture over walls and floors so that it repeats every metre of the world. */
export function repeatingUv(position: Vector3, normal: Vector3): Vector2 {
  const [x, y, z] = position;
  if (Math.abs(normal[1]) > 0.7) return [x, z];
  if (Math.abs(normal[0]) > Math.abs(normal[2])) return [z, -y];
  return [x, -y];
}
