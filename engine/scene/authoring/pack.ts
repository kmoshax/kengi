// Writes .kengi files. engine/scene/scene.zig says which sections there are and what is in them, and this follows it:
// a field that is missing, unknown or of the wrong size stops the conversion.
import { sections, type Field, type Type } from "./layout.ts";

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
  /** Numbers below zero come out as an i32 would. */
  u32(...values: number[]): this {
    for (const v of values) {
      const at = this.room(4);
      this.data.setUint32(at, v >>> 0, true);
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
type Value = number | string | boolean | readonly number[] | Row;
/** The fields of a struct by name, or the parts of a number made of bits. Fields called `unused` are left out. */
export interface Row {
  [field: string]: Value;
}

function put(to: Bytes, type: Type, value: Value | undefined, where: string): void {
  const wrong = (why: string) => new Error(`${where} ${why}`);
  if (value === undefined) throw wrong("is missing");
  switch (type.kind) {
    case "enum":
      return void to.u32(numberOf(type.names, value, where));
    case "bits": {
      const row = value as Row;
      let at = 0,
        all = 0;
      for (const f of type.fields) {
        const v = row[f.name];
        if (v === undefined) throw wrong(`has no ${f.name}`);
        const n = f.names ? numberOf(f.names, v, `${where}.${f.name}`) : Number(v);
        if (!(n >= 0 && n < 2 ** f.bits)) throw wrong(`has no room for ${f.name} ${n}`);
        all += n * 2 ** at;
        at += f.bits;
      }
      return void to.u32(all);
    }
    case "struct": {
      const row = value as Row;
      for (const f of type.fields) put(to, f.type, f.name.startsWith("unused") ? zero(f.type) : row[f.name], `${where}.${f.name}`);
      // Every field was there, so more of them means one that the engine does not know.
      const known = type.fields.filter(f => !f.name.startsWith("unused")).length;
      if (Object.keys(row).length !== known)
        throw wrong(`has fields the engine does not know: ${Object.keys(row).filter(k => !type.fields.some(f => f.name === k))}`);
      return;
    }
    default: {
      const list = typeof value === "number" ? [value] : (value as readonly number[]);
      if (list.length !== type.count) throw wrong(`needs ${type.count} numbers, not ${list.length}`);
      if (type.kind === "f32") to.f32(...list);
      else if (type.kind === "u8") to.u8(...list);
      else to.u32(...list);
    }
  }
}
const zero = (type: Type): number[] => ("count" in type ? Array<number>(type.count).fill(0) : []);
function numberOf(names: Map<string, number>, value: Value, where: string): number {
  const n = typeof value === "string" ? names.get(value) : (value as number);
  if (n === undefined) throw new Error(`${where} cannot be ${value}`);
  return n;
}

export class Pack {
  private sections: Map<string, { field?: Field; bytes: Bytes; count: number }>;
  constructor(kind: "Map" | "Character") {
    this.sections = new Map(sections(kind).map(field => [field.name, { field, bytes: new Bytes(), count: 0 }]));
  }
  private section(name: string) {
    const s = this.sections.get(name);
    if (!s) throw new Error(`there is no section called ${name}`);
    return s;
  }
  /** Adds one item to a section and returns its number. */
  add(name: string, item: Value): number {
    const s = this.section(name);
    put(s.bytes, s.field!.type, item, name);
    return s.count++;
  }
  count(name: string): number {
    return this.section(name).count;
  }
  /** Adds bytes to a section that is a list of bytes, and returns where they start. */
  bytes(name: string, bytes: Uint8Array): number {
    const s = this.section(name);
    s.bytes.add(bytes);
    s.count += bytes.length;
    return s.count - bytes.length;
  }
  /** A section that the engine does not read. */
  extra(name: string, bytes: Uint8Array): void {
    this.sections.set(name, { bytes: new Bytes().add(bytes), count: bytes.length });
  }

  /** Starts with "KENGI001" and the number of sections, then the name in 8 letters, place and size of each. */
  async write(path: string): Promise<number> {
    const out = new Bytes();
    out.add(new TextEncoder().encode("KENGI001")).u32(this.sections.size, 0);
    let at = 16 + this.sections.size * 16;
    for (const [name, { bytes }] of this.sections) {
      if (name.length > 8) throw new Error(`section name too long: ${name}`);
      at = (at + 15) & ~15;
      out.add(new TextEncoder().encode(name.padEnd(8, "\0"))).u32(at, bytes.size);
      at += bytes.size;
    }
    for (const { bytes } of this.sections.values()) {
      while (out.size % 16) out.u8(0);
      out.add(bytes.done());
    }
    await Bun.write(path, out.done());
    return out.size;
  }
}

/** A corner of something that does not move by itself. */
export const corner = (position: V3, normal: V3, uv: [number, number]): Row => ({
  position,
  normal,
  uv,
  color: 0xffffffff,
  joints: [0, 0, 0, 0],
  weights: [255, 0, 0, 0],
});
