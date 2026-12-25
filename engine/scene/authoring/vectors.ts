export type Vector2 = [number, number];
export type Vector3 = [number, number, number];

export function add(a: Vector3, b: Vector3): Vector3 {
  return [a[0] + b[0], a[1] + b[1], a[2] + b[2]];
}

export function subtract(a: Vector3, b: Vector3): Vector3 {
  return [a[0] - b[0], a[1] - b[1], a[2] - b[2]];
}

export function dot(a: Vector3, b: Vector3): number {
  return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
}

export function cross(a: Vector3, b: Vector3): Vector3 {
  return [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
}

export function scale(vector: Vector3, by: number): Vector3 {
  return [vector[0] * by, vector[1] * by, vector[2] * by];
}

export function length(vector: Vector3): number {
  return Math.hypot(...vector);
}

export function unit(vector: Vector3): Vector3 {
  return scale(vector, 1 / length(vector));
}
