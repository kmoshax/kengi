// Finds structs, enums and numbers in the engine's own Zig files, so that nothing here has to repeat them.
import { closing, importedFile, members, source } from "./zig-source.ts";

export interface Field {
  name: string;
  type: Type;
}

export type Type =
  | { kind: "f32" | "u32" | "i32" | "u8"; count: number }
  | { kind: "enum"; names: Map<string, number> }
  /** Parts of one number, the lowest bits first. */
  | { kind: "bits"; fields: BitField[] }
  | { kind: "struct"; name: string; fields: Field[] };

export interface BitField {
  name: string;
  bits: number;
  names: Map<string, number> | undefined;
}

/** `pub const max_players = 64;` */
export function constant(file: string, name: string): number {
  const text = source(file).match(new RegExp(`const ${name}(?:: \\w+)? = ([\\d_* ]+);`))?.[1];
  if (!text) throw new Error(`engine/${file} has no number called ${name}`);
  return text.split("*").reduce((product, factor) => product * Number(factor.replaceAll("_", "")), 1);
}

/** The names of an enum, with their numbers. */
export function namesOf(file: string, name: string): Map<string, number> {
  const type = typeOf(file, name);
  if (type.kind !== "enum") throw new Error(`${name} is not an enum`);
  return type.names;
}

/** The sections of a kind of file, and what each one is a list of. */
export function sections(kind: string): Field[] {
  const file = "scene/scene.zig";
  const text = source(file).match(new RegExp(`const ${kind} = File\\(struct \\{([^}]*)\\}\\)`))?.[1];
  if (!text) throw new Error(`engine/${file} has no file called ${kind}`);

  return members(text).map(member => {
    const [name = "", type = ""] = member.split(": ");
    return { name, type: typeOf(file, type) };
  });
}

/** What a type in `file` is made of. Types inside `near` are looked at first. */
export function typeOf(file: string, text: string, near = ""): Type {
  const list = text.match(/^\[(\d+)\](\w+)$/);
  const kind = list?.[2] ?? text;
  if (kind === "f32" || kind === "u32" || kind === "i32" || kind === "u8") return { kind, count: Number(list?.[1] ?? 1) };

  const elsewhere = text.match(/^(\w+)\.(\w+)$/);
  if (elsewhere) return typeOf(importedFile(file, elsewhere[1]!), elsewhere[2]!);

  if (/^\w+$/.test(text)) return namedType(file, text, near);
  if (text.startsWith("enum")) return { kind: "enum", names: enumNames(text) };
  if (text.startsWith("packed struct")) return { kind: "bits", fields: fieldTexts(text).map(field => bitField(file, field)) };
  if (text.startsWith("extern struct") || text.startsWith("File(")) return structType(file, text);
  throw new Error(`cannot read ${text} in engine/${file}`);
}

function namedType(file: string, name: string, near: string): Type {
  for (const text of [near, source(file)]) {
    const declaration = text.search(new RegExp(`const ${name} = `));
    if (declaration < 0) continue;

    const start = text.indexOf("= ", declaration) + 2;
    const end = closing(text, text.indexOf("{", start)) + 1;
    const type = typeOf(file, text.slice(start, end));
    return type.kind === "struct" ? { ...type, name } : type;
  }
  throw new Error(`engine/${file} has no type called ${name}`);
}

function structType(file: string, text: string): Type {
  const fields = fieldTexts(text).map(field => ({ name: field.name, type: typeOf(file, field.type, bodyOf(text)) }));
  return { kind: "struct", name: "", fields };
}

function enumNames(text: string): Map<string, number> {
  const names = new Map<string, number>();
  let next = 0;
  for (const member of members(bodyOf(text))) {
    const [name = "", value] = member.split(" = ");
    if (name === "_") continue;
    if (value !== undefined) next = Number(value);
    names.set(name, next++);
  }
  return names;
}

function bitField(file: string, { name, type }: FieldText): BitField {
  if (type === "bool") return { name, bits: 1, names: undefined };

  const bits = Number(type.match(/^(?:enum\()?u(\d+)/)?.[1]);
  if (!bits) throw new Error(`cannot tell how large ${name} is in engine/${file}`);
  return { name, bits, names: type.startsWith("enum") ? enumNames(type) : undefined };
}

interface FieldText {
  name: string;
  type: string;
}

/** The fields of a struct, without the values they have by default. */
function fieldTexts(struct: string): FieldText[] {
  return members(bodyOf(struct)).map(member => {
    const colon = member.indexOf(":");
    const [type = ""] = member.slice(colon + 1).split(/ = (?![^{]*\})/);
    return { name: member.slice(0, colon), type: type.trim() };
  });
}

/** What is between the braces. */
function bodyOf(text: string): string {
  return text.slice(text.indexOf("{") + 1, -1);
}
