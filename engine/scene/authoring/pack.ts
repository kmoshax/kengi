// Writes .kengi files. engine/scene/scene.zig says which sections there are and what is in them, and this follows it:
// a field that is missing, unknown or of the wrong size stops the conversion.
import { Bytes } from "./bytes.ts";
import { constant, sections, type BitField, type Field, type Type } from "./layout.ts";
import type { Vector3 } from "./vectors.ts";

type Value = number | string | boolean | readonly number[] | Row;

/** The fields of a struct by name, or the parts of a number made of bits. Fields called `unused` are left out. */
export interface Row {
  [field: string]: Value;
}

interface Section {
  /** Missing when the engine does not read the section. */
  field?: Field;
  bytes: Bytes;
  count: number;
}

export class Pack {
  private sections: Map<string, Section>;
  private scans = new Map<string, number>();
  private kinds = new Map<string, number>();

  constructor() {
    this.sections = new Map(sections("Map").map(field => [field.name, { field, bytes: new Bytes(), count: 0 }]));
  }

  /** Adds one item to a section and returns its number. */
  add(name: string, item: Value): number {
    const section = this.section(name);
    put(section.bytes, section.field!.type, item, name);
    return section.count++;
  }

  /** Names a scanned material, and returns the kind of the materials that are made of it. It is `wide` metres from left to right.
   * With `matched` the colour of a material is what all of it looks like from far away, else it dyes what the pictures show.
   *
   * The `uv` of its corners count metres. Only if it is painted, which means that its `about.json` says `over`, they count pictures. */
  scan(name: string, wide: number, colors: "dyed" | "matched"): number {
    const key = `${name} ${wide} ${colors}`;
    const known = this.scans.get(key);
    if (known !== undefined) return known;

    const kind = constant("shaders/layout.zig", "first_scan") + this.add("scans", { name, wide, colors });
    this.scans.set(key, kind);
    return kind;
  }

  /** Names something that is not in the file but that the game knows, and returns the number of its kind. */
  kind(name: string): number {
    if (!this.kinds.has(name)) this.kinds.set(name, this.add("kinds", { name, first: 0, count: 0 }));
    return this.kinds.get(name)!;
  }

  /** Puts something of a kind upright onto a place. It is `size` times as large as it was made. */
  stand(kind: number, position: Vector3, yaw: number, size: number): void {
    const [right, back] = [Math.cos(yaw) * size, Math.sin(yaw) * size];
    this.add("copies", { position, right: [right, 0, -back], up: [0, size, 0], back: [back, 0, right], kind });
  }

  count(name: string): number {
    return this.section(name).count;
  }

  /** A section that the engine does not read. */
  extra(name: string, bytes: Uint8Array): void {
    this.sections.set(name, { bytes: new Bytes().add(bytes), count: bytes.length });
  }

  /** Starts with "KENGI002" and the number of sections, then the name in 8 letters, place, size and mark of each. */
  async write(path: string): Promise<number> {
    const file = new Bytes();
    file.add(new TextEncoder().encode("KENGI002")).u32(this.sections.size, 0);

    let at = 16 + this.sections.size * 32;
    for (const [name, { field, bytes }] of this.sections) {
      if (name.length > 8) throw new Error(`section name too long: ${name}`);
      at = (at + 15) & ~15;
      file.add(new TextEncoder().encode(name.padEnd(8, "\0"))).u32(at, bytes.size, field ? markOf(field.type) : 0, 0, 0, 0);
      at += bytes.size;
    }

    for (const { bytes } of this.sections.values()) {
      while (file.size % 16) file.u8(0);
      file.add(bytes.done());
    }

    await Bun.write(path, file.done());
    return file.size;
  }

  private section(name: string): Section {
    const section = this.sections.get(name);
    if (!section) throw new Error(`there is no section called ${name}`);
    return section;
  }
}

/** The same as `markOf` in scene.zig: it changes with every field. */
function markOf(type: Type): number {
  const text = type.kind === "struct" ? type.fields.map(field => `${field.name} ${sizeOf(field.type)}, `).join("") : `${sizeOf(type)}`;
  return new TextEncoder().encode(text).reduce((mark, byte) => Math.imul(mark ^ byte, 0x01000193) >>> 0, 0x811c9dc5);
}

function sizeOf(type: Type): number {
  if (type.kind === "struct") return type.fields.reduce((size, field) => size + sizeOf(field.type), 0);
  if (type.kind === "enum" || type.kind === "bits") return 4;
  return type.count * (type.kind === "u8" ? 1 : 4);
}

/** `where` names the value in messages. */
function put(to: Bytes, type: Type, value: Value | undefined, where: string): void {
  if (value === undefined) throw new Error(`${where} is missing`);
  switch (type.kind) {
    case "enum":
      to.u32(numberOf(type.names, value, where));
      break;
    case "bits":
      to.u32(joinBits(type.fields, value as Row, where));
      break;
    case "struct":
      putStruct(to, type.fields, value as Row, where);
      break;
    default:
      putNumbers(to, type, numbersOf(value, type.count), where);
  }
}

/** A name fills what it leaves over with zeros. */
function numbersOf(value: Value, count: number): readonly number[] {
  if (typeof value === "string") return [...new TextEncoder().encode(value.padEnd(count, "\0"))];
  return typeof value === "number" ? [value] : (value as readonly number[]);
}

function putStruct(to: Bytes, fields: Field[], row: Row, where: string): void {
  for (const { name, type } of fields) put(to, type, isUnused(name) ? zeros(type) : row[name], `${where}.${name}`);

  // Every field was there, so more of them means one that the engine does not know.
  const known = fields.filter(field => !isUnused(field.name)).length;
  if (Object.keys(row).length !== known) {
    const unknown = Object.keys(row).filter(key => !fields.some(field => field.name === key));
    throw new Error(`${where} has fields the engine does not know: ${unknown}`);
  }
}

function putNumbers(to: Bytes, type: Type & { count: number }, numbers: readonly number[], where: string): void {
  if (numbers.length !== type.count) throw new Error(`${where} needs ${type.count} numbers, not ${numbers.length}`);
  if (type.kind === "f32") to.f32(...numbers);
  else if (type.kind === "u8") to.u8(...numbers);
  else to.u32(...numbers);
}

function joinBits(fields: BitField[], row: Row, where: string): number {
  let joined = 0;
  let shift = 0;
  for (const { name, bits, names } of fields) {
    const value = row[name];
    if (value === undefined) throw new Error(`${where} has no ${name}`);

    const number = names ? numberOf(names, value, `${where}.${name}`) : Number(value);
    if (!(number >= 0 && number < 2 ** bits)) throw new Error(`${where} has no room for ${name} ${number}`);

    joined += number * 2 ** shift;
    shift += bits;
  }
  return joined;
}

function numberOf(names: Map<string, number>, value: Value, where: string): number {
  const number = typeof value === "string" ? names.get(value) : (value as number);
  if (number === undefined) throw new Error(`${where} cannot be ${value}`);
  return number;
}

function isUnused(field: string): boolean {
  return field.startsWith("unused");
}

function zeros(type: Type): number[] {
  return "count" in type ? Array<number>(type.count).fill(0) : [];
}
