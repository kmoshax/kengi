// Plays every map in a folder, each with several numbers of soldiers, many matches at once, and puts together what was wrong in all of them.
import { mkdirSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { availableParallelism } from "node:os";
import { basename } from "node:path";
import { spawn } from "bun";

/** The card draws no more than this at once without holding everybody up. */
const mostDrawn = 4;
/** A fault that is seen less often than this, in percent, is not worth a line. */
const seldom = 0.3;
const patience = 10 * 60 * 1000;

interface Match {
  name: string;
  map: string;
  bots: string;
}

interface Fault {
  what: string;
  /** In percent of all looks. */
  often: number;
  worst: string;
  after: string;
  place: string;
  match: string;
}

const usage = "engine/kengi tour <game folder> --maps <folder> [--bots 8,12,16] [--blind] [--release] [options of check]";

export async function tour(kengi: string, game: string, given: string[]): Promise<number> {
  const { maps, bots, options } = read(given);
  if (!maps) {
    console.error(usage);
    return 1;
  }

  const build = [kengi, "build", game, ...options.filter(option => option === "--release")];
  if ((await spawn(build, { stdin: "ignore", stdout: "inherit", stderr: "inherit" }).exited) !== 0) return 1;

  const folder = `${game}/.made/tour`;
  rmSync(folder, { recursive: true, force: true });
  const files = readdirSync(maps).filter(file => file.endsWith(".kengi"));
  const matches = files
    .sort()
    .flatMap(file => bots.map((count): Match => ({ name: `${basename(file, ".kengi")}-${count}`, map: `${maps}/${file}`, bots: count })));
  const atOnce = options.includes("--blind") ? Math.ceil(availableParallelism() / 2) : mostDrawn;
  const firstPort = 30000 + (process.pid % 20000);

  const faults: Fault[] = [];
  const bad: string[] = [];
  const waiting = matches.entries();
  const playOneAfterAnother = async () => {
    for (const [number, match] of waiting) {
      const place = `${folder}/${match.name}`;
      mkdirSync(place, { recursive: true });
      const own = ["--map", match.map, "--bots", match.bots, "--port", `${firstPort + number}`, "--problems", place];
      const { said, isFine } = await play([kengi, "check", game, "--built", ...options, ...own]);
      writeFileSync(`${place}/said.txt`, said);
      faults.push(...faultsIn(said, match.name));
      if (!isFine) bad.push(match.name);
      console.log(`${isFine ? "fine " : "WRONG"}  ${match.name}`);
    }
  };
  await Promise.all(Array.from({ length: atOnce }, playOneAfterAnother));

  report(faults);
  console.log(`\n${matches.length - bad.length} of ${matches.length} matches are fine. What they said, and photographs, are in ${folder}`);
  if (bad.length > 0) console.log(`wrong: ${bad.sort().join(", ")}`);
  return bad.length > 0 ? 1 : 0;
}

/** Everything that is not about the tour goes on to `check`. */
function read(given: string[]): { maps?: string; bots: string[]; options: string[] } {
  const options = [...given];
  const take = (name: string) => {
    const at = options.indexOf(name);
    return at < 0 ? undefined : options.splice(at, 2)[1];
  };
  return { maps: take("--maps"), bots: take("--bots")?.split(",") ?? ["12"], options };
}

async function play(command: string[]): Promise<{ said: string; isFine: boolean }> {
  const match = spawn(command, { stdin: "ignore", stdout: "pipe", stderr: "pipe", timeout: patience });
  const [said, complained] = await Promise.all([new Response(match.stdout).text(), new Response(match.stderr).text()]);
  return { said: said + complained, isFine: (await match.exited) === 0 };
}

function faultsIn(said: string, match: string): Fault[] {
  const line = /^(.+): ([\d.]+) % of \d+ looks, worst ([\d.]+ where [\d.]+ is fine), after ([\d.]+ s), number \d+ at (.+)$/gm;
  return [...said.matchAll(line)].map(([, what, often, worst, after, place]) => ({
    what: what!,
    often: Number(often),
    worst: worst!,
    after: after!,
    place: place!,
    match,
  }));
}

/** Each kind once, with the match in which it was seen most often. */
function report(faults: Fault[]): void {
  const kinds = [...Map.groupBy(faults, fault => fault.what).values()].map(all => all.sort((a, b) => b.often - a.often));
  const often = kinds.filter(([most]) => most!.often >= seldom).sort(([a], [b]) => b!.often - a!.often);
  if (often.length > 0) console.log("");
  for (const [most, ...others] of often) {
    const { what, worst, after, place, match } = most!;
    console.log(
      `${most!.often.toFixed(2).padStart(6)} %  ${what}: ${match} after ${after} at ${place}, worst ${worst}, and in ${others.length} others`,
    );
  }
}
