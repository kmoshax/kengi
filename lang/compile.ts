// Compiles a folder of .game files to Zig: bun lang/compile.ts <folder> <output folder> [--watch]
import { existsSync, mkdirSync, readdirSync, readFileSync, rmSync, watch, writeFileSync } from "node:fs";
import type { Item, Source } from "./ast.ts";
import { check, type Reported } from "./checker.ts";
import { Mistake } from "./lexer.ts";
import { parse } from "./parser.ts";
import { write } from "./writer.ts";

/** Either mistakes, or the text of every Zig file. */
export function compile(sources: Source[]): { mistakes: Reported[]; files: Map<string, string> } {
  const items: Item[] = [];
  const mistakes: Reported[] = [];
  const broken = new Set<string>();
  for (const source of sources) {
    if (source.name === "game.game")
      mistakes.push({ source, mistake: new Mistake(0, "a file cannot be called game.game", "its Zig would replace game.zig") });
    const parsed = parse(source);
    items.push(...parsed.items);
    mistakes.push(...parsed.mistakes.map(mistake => ({ source, mistake })));
    parsed.broken.forEach(name => broken.add(name));
  }
  mistakes.push(...check(items, broken));
  mistakes.sort((a, b) => sources.indexOf(a.source) - sources.indexOf(b.source) || a.mistake.pos - b.mistake.pos);
  return { mistakes, files: mistakes.length ? new Map() : write(items) };
}

export function position(text: string, pos: number): { line: number; column: number; before: string } {
  const lines = text.slice(0, pos).split("\n");
  const before = lines.at(-1) ?? "";
  return { line: lines.length, column: before.length + 1, before };
}

export function explain(folder: string, { source, mistake }: Reported): string {
  const { line, column, before } = position(source.text, mistake.pos);
  const text = source.text.split("\n")[line - 1] ?? "";
  const hint = mistake.hint ? ` ${mistake.hint}` : "";
  return `${folder}/${source.name}:${line}:${column}: ${mistake.message}\n  ${text}\n  ${before.replace(/[^\t]/g, " ")}^${hint}`;
}

export function readSources(folder: string): Source[] {
  const names = readdirSync(folder)
    .filter((name: string) => name.endsWith(".game"))
    .sort();
  return names.map((name: string) => ({ name, text: readFileSync(`${folder}/${name}`, "utf8").replaceAll("\r\n", "\n") }));
}

const MADE_BY_US = "// Made from ";

/** Writes only what changed, so Zig has as little as possible to do. */
export function save(files: ReadonlyMap<string, string>, out: string): void {
  mkdirSync(out, { recursive: true });
  for (const [name, text] of files) {
    const path = `${out}/${name}`;
    if (!existsSync(path) || readFileSync(path, "utf8") !== text) writeFileSync(path, text);
  }
  for (const name of readdirSync(out)) {
    if (name.endsWith(".zig") && !files.has(name) && readFileSync(`${out}/${name}`, "utf8").startsWith(MADE_BY_US))
      rmSync(`${out}/${name}`);
  }
}

/** The last text of each file that compiled. While one file has a mistake, the others keep going with it. */
const good = new Map<string, string>();

function build(folder: string, out: string): boolean {
  const start = performance.now();
  const sources = readSources(folder);
  if (sources.length === 0) {
    console.log(`there are no .game files in ${folder}`);
    return false;
  }
  const { mistakes, files } = compile(sources);
  for (const mistake of mistakes) console.log(explain(folder, mistake));
  if (mistakes.length === 0) {
    save(files, out);
    good.clear();
    for (const { name, text } of sources) good.set(name, text);
  } else if (good.size > 0) {
    // Several people may be working on this game. Use the earlier text of the files that have mistakes.
    const wrong = new Set(mistakes.map(m => m.source.name));
    const mixed = sources.flatMap(s => (!wrong.has(s.name) ? [s] : good.has(s.name) ? [{ name: s.name, text: good.get(s.name)! }] : []));
    const second = compile(mixed);
    if (second.mistakes.length === 0) {
      save(second.files, out);
      console.log(`the other files are up to date, with ${[...wrong].join(", ")} as it was before`);
    }
  }
  const result = mistakes.length === 0 ? "ok" : mistakes.length === 1 ? "1 mistake" : `${mistakes.length} mistakes`;
  console.log(`${result} in ${(performance.now() - start).toFixed(1)} ms`);
  return mistakes.length === 0;
}

if (import.meta.main) {
  const [folder = "games/shooter", out = `gen/${folder.split("/").at(-1)}`, mode] = process.argv.slice(2);
  if (!existsSync(folder)) {
    console.log(`there is no folder ${folder}`);
    process.exit(1);
  }
  const ok = build(folder, out);
  if (mode !== "--watch") process.exit(ok ? 0 : 1);
  let wait: ReturnType<typeof setTimeout> | undefined;
  watch(folder, (_: string, name: string | null) => {
    if (!name?.endsWith(".game")) return;
    clearTimeout(wait);
    wait = setTimeout(() => build(folder, out), 5);
  });
}
