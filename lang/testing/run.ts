// Tests the language: bun lang/testing/run.ts
//
// errors/     one file per kind of mistake. `// expect 3:5: message -- hint` lines hold every expected message.
//             A folder in there is one program of several files.
// programs/   programs that run for ten ticks, and the same with a world of blocks in blocks/. `// expect Entity 0: field=value` lines hold the outcome.
import { mkdtempSync, readdirSync, readFileSync, rmSync, statSync } from "node:fs";
import { tmpdir } from "node:os";
import type { Source } from "../ast.ts";
import { MAX_CELLS, MAX_EVENT_BYTES, MAX_KINDS, MAX_MESSAGE, MAX_PLAYERS } from "../limits.ts";
import { compile, explain, position, readSources, save } from "../compile.ts";

const root = `${import.meta.dirname}/../..`;
const here = `${root}/lang/testing`;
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
  const program = Bun.spawn(command, { cwd: root, timeout: 90_000, stdin: "ignore", stdout: "pipe", stderr: "pipe" });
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
  const { mistakes, files } = compile(readSources(`${root}/${folder}`));
  expectSame(`${folder} has no mistakes`, mistakes.map(m => explain(folder, m)).join("\n"), "");
  if (mistakes.length) return undefined;
  const out = `${temporary}/${folder.replaceAll("/", "-")}`;
  save(files, out);
  expectSame(`${folder} makes tidy Zig`, (await run(["zig", "fmt", "--check", out])).output, "");
  return out;
}
const modules = (main: string, gen: string) => [
  "--dep",
  "game",
  "--dep",
  "play",
  "--dep",
  "kit",
  `-Mroot=lang/testing/${main}`,
  "--dep",
  "kit",
  "--dep",
  "play",
  `-Mgame=${gen}/game.zig`,
  "--dep",
  "kit",
  "-Mplay=engine/play.zig",
  "-Mkit=engine/kit.zig",
];
async function testZig(folder: string): Promise<void> {
  const gen = await toZig(folder);
  if (gen) await expectZig(folder, gen);
}
async function expectZig(what: string, gen: string): Promise<void> {
  expectSame(`Zig accepts ${what}`, (await run(["zig", "build-obj", ...modules("check.zig", gen), "-fno-emit-bin"])).output, "");
}

/** The example in SPEC.md must work, since people learn from it. */
async function testSpec(): Promise<void> {
  const text = readFileSync(`${root}/lang/SPEC.md`, "utf8").match(/```game\n(.*?)```/s)?.[1] ?? "";
  const { mistakes, files } = compile([{ name: "spec.game", text }]);
  expectSame("the example in SPEC.md has no mistakes", mistakes.map(m => explain("SPEC.md", m)).join("\n"), "");
  save(files, `${temporary}/spec`);
  if (mistakes.length === 0) await expectZig("the example in SPEC.md", `${temporary}/spec`);
}

async function testPrograms(folder: string): Promise<number> {
  const gen = await toZig(`lang/testing/${folder}`);
  if (!gen) return 0;
  const built = await run(["zig", "build-exe", ...modules("harness.zig", gen), `-femit-bin=${temporary}/${folder}`]);
  expectSame(`Zig accepts ${folder}/`, built.output, "");
  if (!built.ok) return 0;
  const { ok, output } = await run([`${temporary}/${folder}`]);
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

/** The compiler knows a few limits of the engine. */
function testLimits(): void {
  const engine = readFileSync(`${root}/engine/kit.zig`, "utf8") + readFileSync(`${root}/engine/play.zig`, "utf8");
  for (const [name, value] of [
    ["max_players", MAX_PLAYERS],
    ["max_message", MAX_MESSAGE],
    ["event_bytes", MAX_EVENT_BYTES],
    ["max_cells", MAX_CELLS],
    ["max_kinds", MAX_KINDS],
  ] as const) {
    const text = engine.match(new RegExp(`const ${name} = ([\\d_* ]+);`))?.[1] ?? "";
    const found = text.split("*").reduce((product: number, n: string) => product * Number(n.replaceAll("_", "")), 1);
    expectSame(`${name} is the same in lang/limits.ts and engine/`, String(value), String(found));
  }
}

const start = performance.now();
try {
  testLimits();
  const errors = testErrors();
  // Each of these waits for the Zig compiler, so they run side by side.
  const [first, second] = await Promise.all([
    testPrograms("programs"),
    testPrograms("blocks"),
    testZig("game"),
    testZig("waha"),
    testZig("lang/examples"),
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
