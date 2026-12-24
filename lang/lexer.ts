// Turns source text into tokens, and holds the units.

/** A mistake in game code. An empty message means "already reported elsewhere". */
export class Mistake extends Error {
  constructor(
    readonly pos: number,
    message: string,
    readonly hint = "",
  ) {
    super(message);
  }
}

/** Powers of the base units: m/s is { m: 1, s: -1 }. A plain number is {}. */
export type Unit = Readonly<Record<string, number>>;

export const UNITS: ReadonlyMap<string, Unit> = new Map<string, Unit>([
  ["m", { m: 1 }],
  ["s", { s: 1 }],
  ["kg", { kg: 1 }],
  ["L", { L: 1 }],
  ["N", { kg: 1, m: 1, s: -2 }],
  ["rad", { rad: 1 }],
]);

export function combine(a: Unit, b: Unit, sign: 1 | -1): Unit {
  const out: Record<string, number> = { ...a };
  for (const [name, power] of Object.entries(b)) {
    const sum = (out[name] ?? 0) + sign * power;
    if (sum === 0) delete out[name];
    else out[name] = sum;
  }
  return out;
}

export const sameUnit = (a: Unit, b: Unit): boolean => Object.keys(combine(a, b, -1)).length === 0;

export function showUnit(unit: Unit): string {
  const repeat = (sign: 1 | -1) => Object.entries(unit).flatMap(([name, power]) => Array<string>(Math.max(0, power * sign)).fill(name));
  const [up, down] = [repeat(1), repeat(-1)];
  if (up.length + down.length === 0) return "number";
  return (up.join("*") || "1") + down.map(name => `/${name}`).join("");
}

export type Token = {
  readonly kind: "number" | "name" | "symbol" | "end" | "bad";
  readonly text: string;
  readonly pos: number;
  /** First on its line. */
  readonly fresh: boolean;
  /** Only for numbers that have one, such as 5m or 0.5/s. */
  readonly unit?: Unit;
  /** Only for bad tokens. The parser throws it when it gets there. */
  readonly mistake?: Mistake;
};

const UNIT = "(?:rad|kg|m|s|L|N)";
const PATTERN = new RegExp(
  [
    String.raw`(?<space>\s+|//[^\n]*)`,
    String.raw`(?<number>\d+(?:\.\d+)?)(?<unit>(?:/${UNIT}|${UNIT})(?:[*/]${UNIT})*(?![A-Za-z0-9_]))?`,
    String.raw`(?<name>[A-Za-z_]\w*)`,
    String.raw`(?<symbol>=>|\+=|-=|\*=|/=|<=|>=|==|!=|&&|\|\||\.\.|[{}()<>\[\],:=+\-*/%.!?])`,
  ].join("|"),
  "y",
);

const CHARACTER_HINTS: Readonly<Record<string, string>> = {
  ";": "a statement ends at the end of its line",
  '"': "there is no text in this language",
  "'": "there is no text in this language",
  "&": "write `&&`",
  "|": "write `||`",
  "^": "write `m/s/s`, or `x * x`",
};

function readUnit(text: string): Unit {
  let unit: Unit = {};
  let sign: 1 | -1 = 1;
  for (const part of text.split(/([*/])/)) {
    if (part === "/") sign = -1;
    else if (part === "*") sign = 1;
    else unit = combine(unit, UNITS.get(part) ?? {}, sign);
  }
  return unit;
}

export function lex(source: string): Token[] {
  const out: Token[] = [];
  let at = 0;
  let fresh = true;
  const bad = (length: number, message: string, hint = "") => {
    out.push({ kind: "bad", text: source.slice(at, at + length), pos: at, fresh, mistake: new Mistake(at, message, hint) });
    at += length;
    fresh = false;
  };
  while (at < source.length) {
    PATTERN.lastIndex = at;
    const found = PATTERN.exec(source)?.groups;
    if (!found) {
      const character = String.fromCodePoint(source.codePointAt(at) ?? 0);
      bad(character.length, `unexpected \`${character}\``, CHARACTER_HINTS[character]);
      continue;
    }
    const { space, number, unit, name, symbol } = found;
    if (space !== undefined) {
      fresh ||= space.includes("\n");
      at += space.length;
      continue;
    }
    if (number !== undefined) {
      const length = number.length + (unit?.length ?? 0);
      const wrong = /^\w+/.exec(source.slice(at + length))?.[0];
      if (wrong) {
        bad(length + wrong.length, `\`${wrong}\` is not a unit`, `units are ${[...UNITS.keys()].join(", ")}, joined with \`*\` and \`/\``);
        continue;
      }
      out.push({ kind: "number", text: number, pos: at, fresh, ...(unit ? { unit: readUnit(unit) } : {}) });
      at += length;
    } else {
      const text = name ?? symbol ?? "";
      out.push({ kind: name === undefined ? "symbol" : "name", text, pos: at, fresh });
      at += text.length;
    }
    fresh = false;
  }
  out.push({ kind: "end", text: "the end of the file", pos: source.length, fresh: true });
  return out;
}
