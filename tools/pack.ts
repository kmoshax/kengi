// The .kengi file: everything about a map or a model, laid out so the engine can hand it to the GPU as it is.
// It starts with "KENGI001", the number of sections, then for each: name (8 letters), offset, size in bytes.

/** Bytes that grow while they are written. All numbers are little endian. */
export class Bytes {
  private data = new DataView(new ArrayBuffer(1 << 16));
  size = 0;
  private room(n: number): number {
    const at = this.size;
    this.size += n;
    if (this.size > this.data.byteLength) {
      const bigger = new Uint8Array(Math.max(this.size, this.data.byteLength * 2));
      bigger.set(new Uint8Array(this.data.buffer));
      this.data = new DataView(bigger.buffer);
    }
    return at;
  }
  f32(...values: number[]): this {
    for (const v of values) {
      const at = this.room(4);
      this.data.setFloat32(at, v, true);
    }
    return this;
  }
  u32(...values: number[]): this {
    for (const v of values) {
      const at = this.room(4);
      this.data.setUint32(at, v >>> 0, true);
    }
    return this;
  }
  i32(...values: number[]): this {
    for (const v of values) {
      const at = this.room(4);
      this.data.setInt32(at, v, true);
    }
    return this;
  }
  u8(...values: number[]): this {
    for (const v of values) {
      const at = this.room(1);
      this.data.setUint8(at, v);
    }
    return this;
  }
  add(bytes: Uint8Array): this {
    const at = this.room(bytes.length);
    new Uint8Array(this.data.buffer).set(bytes, at);
    return this;
  }
  done(): Uint8Array {
    return new Uint8Array(this.data.buffer, 0, this.size);
  }
}

export type V3 = [number, number, number];
export interface Vertex {
  position: V3;
  normal: V3;
  uv: [number, number];
  /** 0xAABBGGRR */
  color?: number;
  joints?: number[];
  weights?: number[];
}

/** 48 bytes. Must match `Vertex` in shaders/room.slang. */
export function putVertex(to: Bytes, v: Vertex): void {
  to.f32(...v.position).u32(v.color ?? 0xffffffff);
  to.f32(...v.normal).u8(...(v.joints ?? [0, 0, 0, 0]));
  to.f32(...v.uv)
    .u8(...(v.weights ?? [255, 0, 0, 0]))
    .u32(0);
}

export async function writePack(path: string, sections: Record<string, Bytes>): Promise<number> {
  const names = Object.keys(sections);
  const out = new Bytes();
  out.add(new TextEncoder().encode("KENGI001")).u32(names.length, 0);
  let at = 16 + names.length * 16;
  for (const name of names) {
    if (name.length > 8) throw new Error(`section name too long: ${name}`);
    at = (at + 15) & ~15;
    out.add(new TextEncoder().encode(name.padEnd(8, "\0"))).u32(at, sections[name]!.size);
    at += sections[name]!.size;
  }
  for (const name of names) {
    while (out.size % 16) out.u8(0);
    out.add(sections[name]!.done());
  }
  await Bun.write(path, out.done());
  return out.size;
}
