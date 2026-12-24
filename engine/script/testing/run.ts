// Tests the language: bun engine/script/testing/run.ts
//
// errors/     one file per kind of mistake. `// expect 3:5: message -- hint` lines hold every expected message.
//             A folder in there is one program of several files.
// programs/   programs that run for ten ticks, and the same with a world of blocks in blocks/. `// expect Entity 0: field=value` lines hold the outcome.
import { mkdtempSync, readdirSync, readFileSync, rmSync, statSync } from "node:fs";
import { tmpdir } from "node:os";
import type { Source } from "../ast.ts";
import { compile, explain, position, readSources, save } from "../compile.ts";

const engine = `${import.meta.dirname}/../..`;
const here = `${engine}/script/testing`;
const temporary = mkdtempSync(`${tmpdir()}/kengi-lang-`);
let failed = 0;

function expectSame(what: string, got: string, want: string): void {
  if (got === want) return;
  failed++;
  console.log(
    `FAILED ${what}\n  expected: ${want.replaceAll("\n", "\n            ")}\n  got:      ${got.replaceAll("\n", "\n            ")}`,
  );
}
const expectations = (sources: Source[]): string[] =>
  sources.flatMap(s => [...s.text.matchAll(/^\s*\/\/ expect (.*)$/gm)].map(m => m[1] ?? ""));

async function run(command: string[]): Promise<{ ok: boolean; output: string }> {
  const program = Bun.spawn(command, { cwd: engine, timeout: 90_000, stdin: "ignore", stdout: "pipe", stderr: "pipe" });
  const [stdout, stderr, exitCode] = await Promise.all([
    new Response(program.stdout).text(),
    new Response(program.stderr).text(),
    program.exited,
  ]);
  return { ok: exitCode === 0, output: `${stdout}${stderr}` };
}

function testErrors(): number {
  const names = readdirSync(`${here}/errors`).sort();
  for (const name of names) {
    const path = `${here}/errors/${name}`;
    const folder = statSync(path).isDirectory();
    const sources = folder ? readSources(path) : [{ name, text: readFileSync(path, "utf8") }];
    const got = compile(sources).mistakes.map(({ source, mistake }) => {
      const { line, column } = position(source.text, mistake.pos);
      return `${folder ? `${source.name}:` : ""}${line}:${column}: ${mistake.message}${mistake.hint ? ` -- ${mistake.hint}` : ""}`;
    });
    expectSame(`errors/${name}`, got.join("\n") || "no mistakes", expectations(sources).join("\n"));
  }
  return names.length;
}

/** Compiles a folder and returns the folder with its Zig, or nothing when that failed. */
async function toZig(folder: string): Promise<string | undefined> {
  const { mistakes, files } = compile(readSources(`${engine}/${folder}`));
  expectSame(`${folder} has no mistakes`, mistakes.map(m => explain(folder, m)).join("\n"), "");
  if (mistakes.length) return undefined;
  const out = `${temporary}/${folder.replaceAll(/[./]+/g, "-")}`;
  save(files, out);
  expectSame(`${folder} makes tidy Zig`, (await run(["zig", "fmt", "--check", out])).output, "");
  return out;
}
const zigBuild = (step: string, code: string, ...more: string[]) =>
  run(["zig", "build", "--build-file", `${engine}/build.zig`, "--summary", "none", step, `-Dcode=${code}/game.zig`, ...more]);
async function testZig(folder: string): Promise<void> {
  const gen = await toZig(folder);
  if (gen) await expectZig(folder, gen);
}
async function expectZig(what: string, gen: string): Promise<void> {
  expectSame(`Zig accepts ${what}`, (await zigBuild("inspect", gen)).output, "");
}

/** The example in SPEC.md must work, since people learn from it. */
async function testSpec(): Promise<void> {
  const text = readFileSync(`${engine}/script/SPEC.md`, "utf8").match(/```game\n(.*?)```/s)?.[1] ?? "";
  const { mistakes, files } = compile([{ name: "spec.game", text }]);
  expectSame("the example in SPEC.md has no mistakes", mistakes.map(m => explain("SPEC.md", m)).join("\n"), "");
  save(files, `${temporary}/spec`);
  if (mistakes.length === 0) await expectZig("the example in SPEC.md", `${temporary}/spec`);
}

async function testPrograms(folder: string): Promise<number> {
  const gen = await toZig(`script/testing/${folder}`);
  if (!gen) return 0;
  const built = await zigBuild("trial", gen, "-p", `${temporary}/${folder}-program`);
  expectSame(`Zig accepts ${folder}/`, built.output, "");
  if (!built.ok) return 0;
  const { ok, output } = await run([`${temporary}/${folder}-program/bin/trial`]);
  expectSame(`${folder}/ runs`, ok ? "" : output, "");
  const results = new Map(output.split("\n").map(line => [line.split(":")[0] ?? "", line] as const));
  const wanted = expectations(readSources(`${here}/${folder}`));
  for (const want of wanted) {
    const [entity = "", values = ""] = want.split(": ");
    const line = results.get(entity);
    if (values === "gone") expectSame(`${entity} is gone`, line ?? "", "");
    else
      for (const pair of values.split(" ")) {
        const [field = "", value = ""] = pair.split("=");
        const got = line?.match(new RegExp(` ${field}=(\\S+)`))?.[1] ?? "nothing";
        expectSame(`${entity} ${field}`, tidy(got), tidy(value));
      }
  }
  return wanted.length;
}
/** Rounds every number, so 9.5798 and 9.58 are the same. */
const tidy = (value: string) => value.replace(/-?\d+(\.\d+)?/g, n => String(Number(Number(n).toFixed(2))));

const start = performance.now();
try {
  const errors = testErrors();
  // Each of these waits for the Zig compiler, so they run side by side.
  const [first, second] = await Promise.all([
    testPrograms("programs"),
    testPrograms("blocks"),
    testZig("../games/shooter"),
    testZig("../games/waha"),
    testZig("script/examples"),
    testSpec(),
  ]);
  const programs = first + second;
  console.log(
    `${failed ? `${failed} FAILED` : "ok"}: ${errors} mistakes, ${programs} outcomes, games and examples, in ${((performance.now() - start) / 1000).toFixed(1)} s`,
  );
} finally {
  rmSync(temporary, { recursive: true });
}
process.exit(failed ? 1 : 0);
