// Reads numbers and words out of the files of the original game.
import type { Vector3 } from "../../../engine/scene/authoring/vectors.ts";

export function rows<Row>(data: DataView, size: number, read: (data: DataView, at: number) => Row): Row[] {
  return Array.from({ length: Math.floor(data.byteLength / size) }, (_, i) => read(data, i * size));
}

export function int(data: DataView, at: number): number {
  return data.getInt32(at, true);
}

export function float(data: DataView, at: number): number {
  return data.getFloat32(at, true);
}

export function vector(data: DataView, at: number): Vector3 {
  return [float(data, at), float(data, at + 4), float(data, at + 8)];
}

export function text(data: DataView, at: number, size: number): string {
  const bytes = new Uint8Array(data.buffer, data.byteOffset + at, size);
  const end = bytes.indexOf(0);
  return new TextDecoder("latin1").decode(end < 0 ? bytes : bytes.subarray(0, end));
}
