// Reads the engine's own Zig files as text. It understands plain declarations only, and stops with a message at anything else.
import { readFileSync } from "node:fs";

const texts = new Map<string, string>();

/** A file in engine/, without its comments. */
export function source(file: string): string {
  const known = texts.get(file);
  if (known !== undefined) return known;

  const text = readFileSync(`${import.meta.dirname}/../../${file}`, "utf8").replace(/\/\/.*$/gm, "");
  texts.set(file, text);
  return text;
}

/** The file behind `const name = @import("package");`. build.zig says where each package begins. */
export function importedFile(file: string, name: string): string {
  const target = source(file).match(new RegExp(`const ${name} = @import\\("([\\w.]+)"\\);`))?.[1];
  const path = target && source("build.zig").match(new RegExp(`\\.${target} = \\.\\{ "([^"]+)"`))?.[1];
  if (!path) throw new Error(`engine/${file} imports no package as ${name}`);
  return path;
}

/** Where the bracket that opens at `start` is closed. */
export function closing(text: string, start: number): number {
  let depth = 0;
  for (let i = start; i < text.length; i++) {
    if ("({[".includes(text[i]!)) depth++;
    if (")}]".includes(text[i]!) && --depth === 0) return i;
  }
  throw new Error("a bracket is never closed");
}

/** The fields between the braces of a struct or an enum, without its functions and constants. */
export function members(body: string): string[] {
  const fields: string[] = [];
  let start = skipSpace(body, 0);

  while (start < body.length) {
    const declaration = body.slice(start).match(/^(?:pub )?(const|fn)\b/)?.[1];
    let end: number;
    if (declaration === "fn") end = closing(body, findOutsideBrackets(body, "{", start));
    else if (declaration === "const") end = findOutsideBrackets(body, ";", start);
    else {
      end = findOutsideBrackets(body, ",", start);
      fields.push(body.slice(start, end).trim());
    }
    start = skipSpace(body, end + 1);
  }
  return fields;
}

function skipSpace(text: string, start: number): number {
  return start + text.slice(start).search(/\S|$/);
}

/** The end of the text when `wanted` is not there. */
function findOutsideBrackets(text: string, wanted: string, start: number): number {
  let i = start;
  while (i < text.length && text[i] !== wanted) i = "({[".includes(text[i]!) ? closing(text, i) + 1 : i + 1;
  return i;
}
