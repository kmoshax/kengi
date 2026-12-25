// Reads a compiled level (.bsp, version 19, or 21 of the two expansions). Everything stays in its own units and directions.
import type { Vector2, Vector3 } from "../../../engine/scene/authoring/vectors.ts";

const enum Lump {
  Shaders,
  Planes,
  Lightmaps,
  Surfaces,
  Vertices,
  Indices,
  Sides = 11,
  Brushes,
  Models,
  Entities,
  Ground = 22,
  Props = 25,
}

export type Bsp = ReturnType<typeof readBsp>;
export type Model = Bsp["models"][number];
export type Surface = Bsp["surfaces"][number];
export type Brush = Bsp["brushes"][number];
export type Ground = Bsp["grounds"][number];

export type Entity = Record<string, string>;

export function readBsp(file: ArrayBuffer) {
  const header = new DataView(file);
  const kind = `${text(header, 0, 4)} ${header.getInt32(4, true)}`;
  if (kind !== "2015 19" && kind !== "EALA 21") throw new Error(`not a level that can be read: ${kind}`);

  const lump = (which: Lump) => new DataView(file, header.getInt32(12 + which * 8, true), header.getInt32(16 + which * 8, true));
  const entities = lump(Lump.Entities);

  return {
    shaders: rows(lump(Lump.Shaders), 140, (data, at) => ({
      name: text(data, at, 64),
      flags: int(data, at + 64),
      contents: int(data, at + 68),
    })),
    planes: rows(lump(Lump.Planes), 16, (data, at) => ({ normal: vector(data, at), far: float(data, at + 12) })),
    /** The plane of each side of a brush. */
    sides: rows(lump(Lump.Sides), 12, int),
    brushes: rows(lump(Lump.Brushes), 12, (data, at) => ({
      firstSide: int(data, at),
      sides: int(data, at + 4),
      shader: int(data, at + 8),
    })),
    models: rows(lump(Lump.Models), 40, (data, at) => ({
      firstSurface: int(data, at + 24),
      surfaces: int(data, at + 28),
      firstBrush: int(data, at + 32),
      brushes: int(data, at + 36),
    })),
    vertices: rows(lump(Lump.Vertices), 44, (data, at) => ({
      position: vector(data, at),
      uv: [float(data, at + 12), float(data, at + 16)] as Vector2,
      normal: vector(data, at + 28),
    })),
    /** Counted from the first vertex of a surface. */
    indices: rows(lump(Lump.Indices), 4, int),
    surfaces: rows(lump(Lump.Surfaces), 108, (data, at) => ({
      shader: int(data, at),
      kind: int(data, at + 8),
      firstVertex: int(data, at + 12),
      vertices: int(data, at + 16),
      firstIndex: int(data, at + 20),
      indices: int(data, at + 24),
      /** How many points a curved one has in each row of its net. */
      wide: int(data, at + 96),
    })),
    /** Pieces of open ground: nine rows of nine heights, 64 apart. */
    grounds: rows(lump(Lump.Ground), 388, (data, at) => ({
      corner: [data.getInt8(at + 36) * 64, data.getInt8(at + 37) * 64, data.getInt16(at + 38, true)] as Vector3,
      shader: data.getUint16(at + 40, true),
      heights: Array.from({ length: 81 }, (_, i) => data.getUint8(at + 304 + i) * 2),
    })),
    entities: parseEntities(text(entities, 0, entities.byteLength)),
    props: rows(lump(Lump.Props), 164, (data, at) => ({
      model: text(data, at, 128),
      origin: vector(data, at + 128),
      angles: vector(data, at + 140),
      scale: float(data, at + 152),
    })),
  };
}

/** `{ "classname" "light" "origin" "0 0 0" }`, one after the other. */
function parseEntities(text: string): Entity[] {
  return [...text.matchAll(/\{([^}]*)\}/g)].map(block => {
    const pairs = block[1]!.matchAll(/"([^"]*)"\s+"([^"]*)"/g);
    return Object.fromEntries([...pairs].map(pair => [pair[1]!, pair[2]!]));
  });
}

function rows<Row>(data: DataView, size: number, read: (data: DataView, at: number) => Row): Row[] {
  return Array.from({ length: Math.floor(data.byteLength / size) }, (_, i) => read(data, i * size));
}

function int(data: DataView, at: number): number {
  return data.getInt32(at, true);
}

function float(data: DataView, at: number): number {
  return data.getFloat32(at, true);
}

function vector(data: DataView, at: number): Vector3 {
  return [float(data, at), float(data, at + 4), float(data, at + 8)];
}

function text(data: DataView, at: number, size: number): string {
  const bytes = new Uint8Array(data.buffer, data.byteOffset + at, size);
  const end = bytes.indexOf(0);
  return new TextDecoder("latin1").decode(end < 0 ? bytes : bytes.subarray(0, end));
}
