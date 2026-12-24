// Reads structs, enums and numbers out of the engine's own Zig files, so that nothing here has to repeat them.
// It understands plain declarations only, and stops with a message at anything else.
import { readFileSync } from "node:fs";

const texts = new Map<string, string>();
/** A file in engine/, without its comments. */
function source(file: string): string {
  const known = texts.get(file);
  if (known !== undefined) return known;
  const text = readFileSync(`${import.meta.dirname}/../../${file}`, "utf8").replace(/\/\/.*$/gm, "");
  texts.set(file, text);
  return text;
}

/** `pub const max_players = 64;` */
export function constant(file: string, name: string): number {
  const text = source(file).match(new RegExp(`const ${name}(?:: \\w+)? = ([\\d_* ]+);`))?.[1];
  if (!text) throw new Error(`engine/${file} has no number called ${name}`);
  return text.split("*").reduce((product, n) => product * Number(n.replaceAll("_", "")), 1);
}

/** The file behind `const name = @import("package");`. build.zig says where each package begins. */
function imported(file: string, name: string): string {
  const target = source(file).match(new RegExp(`const ${name} = @import\\("([\\w.]+)"\\);`))?.[1];
  const path = target && source("build.zig").match(new RegExp(`\\.${target} = \\.\\{ "([^"]+)"`))?.[1];
  if (!path) throw new Error(`engine/${file} imports no package as ${name}`);
  return path;
}

/** The end of what opens at `at`. */
function closing(text: string, at: number): number {
  let depth = 0;
  for (let i = at; i < text.length; i++) {
    if ("({[".includes(text[i]!)) depth++;
    if (")}]".includes(text[i]!) && --depth === 0) return i;
  }
  throw new Error("a bracket is never closed");
}
/** The fields between the braces of a struct or an enum, without its functions and constants. */
function members(body: string): string[] {
  const out: string[] = [];
  let at = 0;
  while ((at += body.slice(at).search(/\S|$/)) < body.length) {
    const declaration = body.slice(at).match(/^(pub )?(const|fn)\b/);
    const function_ = declaration?.[2] === "fn";
    const end = declaration && !function_ ? ";" : function_ ? "{" : ",";
    let i = at;
    while (i < body.length && body[i] !== end) i = "({[".includes(body[i]!) ? closing(body, i) + 1 : i + 1;
    if (function_) i = closing(body, i);
    if (!declaration) out.push(body.slice(at, i).trim());
    at = i + 1;
  }
  return out;
}

export interface Field {
  name: string;
  type: Type;
}
export type Type =
  | { kind: "f32" | "u32" | "i32" | "u8"; count: number }
  | { kind: "enum"; names: Map<string, number> }
  /** Parts of one number, the lowest bits first. */
  | { kind: "bits"; fields: { name: string; bits: number; names: Map<string, number> | undefined }[] }
  | { kind: "struct"; name: string; fields: Field[] };

/** What a type in `file` is made of. Types inside `near` are looked at first. */
export function typeOf(file: string, text: string, near = ""): Type {
  const list = text.match(/^\[(\d+)\](\w+)$/);
  const kind = list?.[2] ?? text;
  if (kind === "f32" || kind === "u32" || kind === "i32" || kind === "u8") return { kind, count: Number(list?.[1] ?? 1) };
  const elsewhere = text.match(/^(\w+)\.(\w+)$/);
  if (elsewhere) return typeOf(imported(file, elsewhere[1]!), elsewhere[2]!);
  if (/^\w+$/.test(text)) {
    for (const where of [near, source(file)]) {
      const at = where.search(new RegExp(`const ${text} = `));
      if (at < 0) continue;
      const from = where.indexOf("= ", at) + 2;
      const type = typeOf(file, where.slice(from, closing(where, where.indexOf("{", from)) + 1));
      return type.kind === "struct" ? { ...type, name: text } : type;
    }
    throw new Error(`engine/${file} has no type called ${text}`);
  }
  const body = text.slice(text.indexOf("{") + 1, -1);
  if (text.startsWith("enum")) {
    let next = 0;
    const names = new Map<string, number>();
    for (const m of members(body)) {
      const [name = "", value] = m.split(" = ");
      if (name === "_") continue;
      next = value === undefined ? next : Number(value);
      names.set(name, next++);
    }
    return { kind: "enum", names };
  }
  const fields = members(body).map(m => {
    const colon = m.indexOf(":");
    return {
      name: m.slice(0, colon),
      text: m
        .slice(colon + 1)
        .split(/ = (?![^{]*\})/)[0]!
        .trim(),
    };
  });
  if (text.startsWith("packed struct"))
    return {
      kind: "bits",
      fields: fields.map(({ name, text }) => {
        if (text === "bool") return { name, bits: 1, names: undefined };
        const bits = Number(text.match(/^(?:enum\()?u(\d+)/)?.[1]);
        if (!bits) throw new Error(`cannot tell how large ${name} is in engine/${file}`);
        const type = text.startsWith("enum") ? typeOf(file, text) : undefined;
        return { name, bits, names: type?.kind === "enum" ? type.names : undefined };
      }),
    };
  if (!text.startsWith("extern struct") && !text.startsWith("File(")) throw new Error(`cannot read ${text} in engine/${file}`);
  return { kind: "struct", name: "", fields: fields.map(f => ({ name: f.name, type: typeOf(file, f.text, body) })) };
}

/** The sections of a kind of file, and what each one is a list of. */
export function sections(kind: string): Field[] {
  const file = "scene/scene.zig";
  const text = source(file).match(new RegExp(`const ${kind} = File\\(struct \\{([^}]*)\\}\\)`))?.[1];
  if (!text) throw new Error(`engine/${file} has no file called ${kind}`);
  return members(text).map(m => {
    const [name = "", type = ""] = m.split(": ");
    return { name, type: typeOf(file, type) };
  });
}

/** The names of an enum, with their numbers. */
export function namesOf(file: string, name: string): Map<string, number> {
  const type = typeOf(file, name);
  if (type.kind !== "enum") throw new Error(`${name} is not an enum`);
  return type.names;
}
