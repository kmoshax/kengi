// Finds out what every name means and what type every value has, and reports what does not fit.
import type {
  Condition,
  ConstItem,
  EntityItem,
  Expr,
  FieldNode,
  FnItem,
  Init,
  Item,
  Local,
  SceneItem,
  SceneStep,
  Source,
  Statement,
  StructItem,
  Type,
  TypeNode,
  World,
} from "./ast.ts";
import { num, show } from "./ast.ts";
import type { Unit } from "./lexer.ts";
import { MAX_CELLS, MAX_EVENT_BYTES, MAX_MESSAGE, MAX_PLAYERS } from "./limits.ts";
import { combine, Mistake, sameUnit, showUnit, UNITS } from "./lexer.ts";

export type Reported = { source: Source; mistake: Mistake };

const NUMBER = num();
const BOOL: Type = { k: "bool" };
const NOTHING: Type = { k: "nothing" };
const METRE: Unit = { m: 1 };
const M3 = num(3, METRE);
const SPEED3 = num(3, { m: 1, s: -1 });
const V3 = num(3);
const RAD = num(1, { rad: 1 });
const SECONDS = num(1, { s: 1 });

/** Structs the engine makes. */
const BUILTIN_STRUCTS: Readonly<Record<string, ReadonlyMap<string, Type>>> = {
  Moved: new Map<string, Type>([
    ["position", M3],
    ["velocity", SPEED3],
    ["grounded", BOOL],
  ]),
  BlockHit: new Map<string, Type>([
    ["distance", num(1, METRE)],
    ["place", M3],
    ["before", M3],
  ]),
  input: new Map<string, Type>([
    ["move", num(2)],
    ["yaw", RAD],
    ["pitch", RAD],
    ["pick", NUMBER],
  ]),
};
/** What an entity knows about itself. */
const SELF: Readonly<Record<string, Type | undefined>> = { slot: NUMBER, me: BOOL, input: { k: "struct", name: "input" } };
const SELF_NAMES = [...Object.keys(SELF), "id"];
const ENGINE_FUNCTIONS: Readonly<Record<string, string>> = { update: "update(dt: s)", join: "join()", view: "view()" };

type Signature = { params: [string, Type][]; result: Type; needs?: "entity" | "view" | "change" | "column" };
/** Stands for the kinds of the game's own `blocks`. */
const KIND: Type = { k: "enum", name: "blocks" };
const FIXED: Readonly<Record<string, Signature | undefined>> = {
  sqrt: { params: [["x", NUMBER]], result: NUMBER },
  sin: { params: [["angle", RAD]], result: NUMBER },
  cos: { params: [["angle", RAD]], result: NUMBER },
  aim: {
    params: [
      ["yaw", RAD],
      ["pitch", RAD],
    ],
    result: V3,
  },
  slide: {
    params: [
      ["position", M3],
      ["velocity", SPEED3],
      ["size", M3],
      ["step_up", num(1, METRE)],
      ["dt", SECONDS],
    ],
    result: { k: "struct", name: "Moved" },
  },
  ray_level: {
    params: [
      ["from", M3],
      ["direction", V3],
      ["reach", num(1, METRE)],
    ],
    result: num(1, METRE),
  },
  ray_box: {
    params: [
      ["from", M3],
      ["direction", V3],
      ["center", M3],
      ["size", M3],
    ],
    result: { k: "optional", of: num(1, METRE) },
  },
  place: { params: [["n", NUMBER]], result: M3, needs: "entity" },
  noise: { params: [["point", V3]], result: NUMBER },
  clock: { params: [], result: SECONDS, needs: "entity" },
  draw_sky: {
    params: [
      ["sun_yaw", RAD],
      ["sun_height", RAD],
      ["dust", NUMBER],
    ],
    result: NOTHING,
    needs: "view",
  },
  draw_ground: { params: [["color", V3]], result: NOTHING, needs: "view" },
  layer: {
    params: [
      ["from", NUMBER],
      ["to", NUMBER],
      ["kind", KIND],
    ],
    result: NOTHING,
    needs: "column",
  },
  block_at: { params: [["position", M3]], result: KIND },
  ray_block: {
    params: [
      ["from", M3],
      ["direction", V3],
      ["reach", num(1, METRE)],
    ],
    result: { k: "optional", of: { k: "struct", name: "BlockHit" } },
  },
  put_block: {
    params: [
      ["position", M3],
      ["kind", KIND],
    ],
    result: NOTHING,
    needs: "change",
  },
  draw_panel: {
    params: [
      ["center", num(2)],
      ["size", num(2)],
      ["color", V3],
    ],
    result: NOTHING,
    needs: "view",
  },
  camera: {
    params: [
      ["position", M3],
      ["yaw", RAD],
      ["pitch", RAD],
    ],
    result: NOTHING,
    needs: "view",
  },
  characters: { params: [], result: NUMBER, needs: "view" },
  draw_character: {
    params: [
      ["model", NUMBER],
      ["feet", M3],
      ["yaw", RAD],
      ["pitch", RAD],
      ["velocity", SPEED3],
      ["grounded", BOOL],
      ["bent", NUMBER],
      ["lying", NUMBER],
    ],
    result: NOTHING,
    needs: "view",
  },
  character_holds: {
    params: [
      ["begin", M3],
      ["right_hand", num(1, METRE)],
      ["left_hand", num(1, METRE)],
    ],
    result: NOTHING,
    needs: "view",
  },
  draw_box_aimed: {
    params: [
      ["center", M3],
      ["size", M3],
      ["yaw", RAD],
      ["pitch", RAD],
      ["color", V3],
    ],
    result: NOTHING,
    needs: "view",
  },
  draw_box: {
    params: [
      ["center", M3],
      ["size", M3],
      ["yaw", RAD],
      ["color", V3],
    ],
    result: NOTHING,
    needs: "view",
  },
};
/** These work with any unit. `vector` says what they accept. */
const GENERIC: Readonly<Record<string, { params: string[]; vector: "never" | "always" | "either" } | undefined>> = {
  abs: { params: ["x"], vector: "never" },
  floor: { params: ["x"], vector: "never" },
  min: { params: ["a", "b"], vector: "never" },
  max: { params: ["a", "b"], vector: "never" },
  clamp: { params: ["x", "low", "high"], vector: "never" },
  approach: { params: ["from", "to", "step"], vector: "either" },
  length: { params: ["v"], vector: "always" },
  normalize: { params: ["v"], vector: "always" },
  dot: { params: ["a", "b"], vector: "always" },
  cross: { params: ["a", "b"], vector: "always" },
};
const BUILTIN_FUNCTIONS = [...Object.keys(FIXED), ...Object.keys(GENERIC)];
const BUILTIN_TYPES = ["number", "bool", "vec2", "vec3", "id", "Moved", "BlockHit"];
/** Names that the generated Zig needs for itself. */
const TAKEN_TOP = ["g", "kit", "play", "entities", "events", "level", "places", "buttons", "Context", "maybe", "rounds"];
const TAKEN_MEMBERS = ["capacity", "controlled", "local_fields", "angle_fields"];

const OTHER_LANGUAGES: Readonly<Record<string, string>> = {
  null: "none",
  nil: "none",
  None: "none",
  undefined: "none",
  int: "number",
  float: "number",
  f32: "number",
  i32: "number",
  u32: "number",
  double: "number",
  boolean: "bool",
  Vector3: "vec3",
  Vec3: "vec3",
  Vector2: "vec2",
  Vec2: "vec2",
  atan2: "dot() and cross()",
  lerp: "approach",
  distance: "length(a - b)",
  normalized: "normalize",
  magnitude: "length",
  raycast: "ray_level",
};

const MAX_ROUNDS = 1_000_000;
const MAX_BLOCKS = 100_000;

/** A value known before the game runs. Enum cases are text, and structs are maps. */
type Value = number | number[] | boolean | string | ReadonlyMap<string, Value>;
type Flow = "next" | "return" | "jump";

const quote = (names: readonly string[]) => names.map(name => `\`${name}\``).join(", ");

/** How many letters must be added, removed, replaced or swapped to get from one word to the other. */
function distance(a: string, b: string): number {
  const rows = [Array.from({ length: b.length + 1 }, (_, j) => j)];
  const at = (i: number, j: number) => rows[i]?.[j] ?? Infinity;
  for (let i = 1; i <= a.length; i++) {
    const row = [i];
    rows.push(row);
    for (let j = 1; j <= b.length; j++) {
      const swapped = a[i - 1] === b[j - 2] && a[i - 2] === b[j - 1] ? at(i - 2, j - 2) + 1 : Infinity;
      row.push(Math.min(at(i - 1, j) + 1, at(i, j - 1) + 1, at(i - 1, j - 1) + (a[i - 1] === b[j - 1] ? 0 : 1), swapped));
    }
  }
  return at(a.length, b.length);
}
function suggest(word: string, names: Iterable<string>): string {
  const known = OTHER_LANGUAGES[word];
  if (known) return `did you mean \`${known}\`?`;
  const plain = (name: string) => name.toLowerCase().replaceAll("_", "");
  let best = "";
  let score = Math.max(1, Math.floor(word.length / 3)) + 0.5;
  for (const name of names) {
    const [a, b] = [plain(word), plain(name)];
    const d = a === b ? 0 : a.length >= 3 && b.startsWith(a) ? 1 : distance(a, b);
    if (d < score && d < name.length) [best, score] = [name, d];
  }
  return best && `did you mean \`${best}\`?`;
}

/** A literal without a unit, or arithmetic on such literals. It can stand for any unit where a start value is given. */
function isPlain(e: Expr): boolean {
  switch (e.k) {
    case "number":
      return !e.unit;
    case "name":
      return e.meaning?.k === "local" && e.meaning.local.plain;
    case "unary":
      return e.op === "-" && isPlain(e.of);
    case "vector":
      return e.parts.every(isPlain);
    case "binary":
      return e.type?.k === "num" && isPlain(e.left) && isPlain(e.right);
    case "call":
      return ["abs", "floor", "min", "max", "clamp"].includes(e.name) && e.args.every(isPlain);
    default:
      return false;
  }
}
/** The literal 0, or a vector of them. It fits any unit everywhere. */
function isZero(e: Expr): boolean {
  if (e.k === "vector") return e.parts.every(isZero);
  if (e.k === "unary") return e.op === "-" && isZero(e.of);
  return e.k === "number" && !e.unit && Number(e.text) === 0;
}
function same(a: Type, b: Type): boolean {
  if (a.k === "num" && b.k === "num") return a.n === b.n && sameUnit(a.unit, b.unit);
  if (a.k === "optional" && b.k === "optional") return same(a.of, b.of);
  if (a.k === "id" && b.k === "id") return a.of === b.of;
  if (a.k === "entity" && b.k === "entity") return a.name === b.name && a.loop === b.loop;
  return a.k === b.k && show(a) === show(b);
}

export function check(items: Item[], broken: ReadonlySet<string>): Reported[] {
  const reported: Reported[] = [];
  const tops = new Map<string, Item>();
  let source: Source = items[0]?.source ?? { name: "", text: "" };
  /** The function being checked, and the names it can see. */
  let fn: FnItem | undefined;
  let entity: EntityItem | undefined;
  let scopes: Map<string, Local>[] = [];
  let loops = 0;

  /** Counts every mistake, also those that only follow from another one. */
  let failures = 0;

  function fail(pos: number, message: string, hint = ""): never {
    throw new Mistake(pos, message, hint);
  }
  /** For what follows from a mistake that has been reported already. */
  function silent(): never {
    throw new Mistake(0, "");
  }
  /** Runs one independent piece, so that a mistake in it does not hide mistakes in the next. */
  function attempt<T>(run: () => T): T | undefined {
    try {
      return run();
    } catch (error) {
      if (!(error instanceof Mistake)) throw error;
      failures++;
      report(error);
      return undefined;
    }
  }
  function report(mistake: Mistake): void {
    if (mistake.message && !reported.some(r => r.source === source && r.mistake.pos === mistake.pos)) reported.push({ source, mistake });
  }
  const place = (item: Item) =>
    `on line ${item.source.text.slice(0, item.pos).split("\n").length}${item.source === source ? "" : ` of ${item.source.name}`}`;
  const kindOf = (item: Item) => (item.k === "fn" ? "a function" : `${"aeiou".includes(item.k[0]!) ? "an" : "a"} ${item.k}`);

  // ---- types ----

  function resolve(node: TypeNode): Type {
    const found = resolveBare(node);
    return node.optional ? { k: "optional", of: found } : found;
  }
  function resolveBare(node: TypeNode): Type {
    if ("type" in node) return node.type;
    if ("idOf" in node) return { k: "id", of: findEntity(node.idOf, node.pos).name };
    if (node.name === "Moved" || node.name === "BlockHit") return { k: "struct", name: node.name };
    if (broken.has(node.name)) return silent();
    const item = tops.get(node.name);
    if (item?.k === "enum") return { k: "enum", name: item.name };
    if (item?.k === "struct" || item?.k === "event") return { k: "struct", name: item.name };
    if (item?.k === "entity") return fail(node.pos, "an entity cannot be kept or passed along", `keep its id: \`id<${item.name}>\``);
    const types = [...tops.values()].filter(t => t.k === "enum" || t.k === "struct").map(t => t.name);
    return fail(node.pos, `there is no type called \`${node.name}\``, suggest(node.name, [...types, ...BUILTIN_TYPES]));
  }
  function findEntity(name: string, pos: number): EntityItem {
    const item = tops.get(name);
    if (item?.k === "entity") return item;
    if (broken.has(name)) return silent();
    const names = [...tops.values()].filter(t => t.k === "entity").map(t => t.name);
    return fail(pos, item ? `\`${name}\` is not an entity` : `there is no entity called \`${name}\``, suggest(name, names));
  }
  const buttons = () => items.flatMap(item => (item.k === "controls" ? item.buttons : []));
  function partsOf(name: string): ReadonlyMap<string, Type> {
    const builtin = BUILTIN_STRUCTS[name];
    if (name === "input" && builtin) return new Map([...builtin, ...buttons().map(b => [b.name, BOOL] as const)]);
    if (builtin) return builtin;
    const item = tops.get(name);
    if (item?.k !== "struct" && item?.k !== "event" && item?.k !== "entity") return silent();
    return new Map(item.fields.map(f => [f.name, f.type ?? { k: "bad" }]));
  }

  // ---- names ----

  const findLocal = (name: string) => scopes.findLast(scope => scope.has(name))?.get(name);
  const findField = (name: string) => entity?.fields.find(f => f.name === name);

  function visibleNames(): string[] {
    return [
      ...scopes.flatMap(scope => [...scope.keys()]),
      ...(entity && fn ? [...entity.fields.map(f => f.name), ...SELF_NAMES] : []),
      ...[...tops.values()].filter(t => t.k === "const").map(t => t.name),
    ];
  }
  /** One name never means two things in the same place, so nothing can be hidden by accident. */
  function checkNew(name: string, pos: number): void {
    const already = (what: string) => fail(pos, `\`${name}\` is already ${what}`, "pick another name");
    if (UNITS.has(name)) fail(pos, `\`${name}\` is a unit and cannot be a name`);
    if (BUILTIN_TYPES.includes(name)) already("built in");
    if (entity && SELF_NAMES.includes(name)) already("built in");
    const local = findLocal(name);
    if (local) already(`a name here, on line ${source.text.slice(0, local.pos).split("\n").length}`);
    if (findField(name)) already(`a field of ${entity!.name}`);
    if (entity?.fns.some(f => f.name === name)) already(`a function of ${entity.name}`);
    const top = tops.get(name);
    if (top) already(`${kindOf(top)}, ${place(top)}`);
  }
  function declare(name: string, pos: number, type: Type, kind: Local["kind"], plain = false): Local {
    const local: Local = { name, pos, type, kind, plain, reads: 0, changed: false, zig: name };
    const clash = attempt(() => (checkNew(name, pos), true)) === undefined;
    scopes.at(-1)!.set(name, clash ? { ...local, type: { k: "bad" } } : local);
    return local;
  }

  // ---- values ----

  const forgotDt = (want: Unit, got: Unit) => findLocal("dt") !== undefined && sameUnit(want, combine(got, { s: 1 }, 1));

  function mismatch(e: Expr, what: string, want: Type, got: Type): never {
    let hint = "";
    if (want.k === "num" && got.k === "num") {
      if (want.n !== got.n) {
        hint =
          want.n === 1 ? "use `length(...)`, or one part such as `.x`" : isZero(e) ? `write \`(${Array(want.n).fill(0).join(", ")})\`` : "";
      } else if (isPlain(e) && e.k === "number") hint = `write \`${e.text}${showUnit(want.unit).replace(/^1\//, "/")}\``;
      else if (forgotDt(want.unit, got.unit)) hint = "did you forget `* dt`?";
      else if (forgotDt(got.unit, want.unit)) hint = "did you mean to divide by `dt`?";
    } else if (got.k === "optional" && same(got.of, want)) return fail(e.pos, "this can be `none`", "use `if let x = ... { }`");
    else if (want.k === "id" && got.k === "entity") hint = "did you mean its `.id`?";
    return fail(e.pos, `${what} needs ${show(want)}, but this is ${show(got)}`, hint);
  }
  /** Checks that a value can go where `want` is expected. `start` allows literals without their unit. */
  function fit(e: Expr, want: Type, start: boolean, what: string): void {
    if (want.k === "bad") silent();
    if (e.k === "none") {
      if (want.k !== "optional") fail(e.pos, `${what} needs ${show(want)}, which cannot be \`none\``);
      e.type = want;
    } else if (e.k === "vector" && want.k === "optional") {
      fit(e, want.of, start, what);
    } else if (e.k === "vector" && want.k === "num" && want.n === e.parts.length) {
      for (const part of e.parts) fit(part, num(1, want.unit), start, `each part of ${what}`);
      e.type = want;
    } else if (e.k === "if") {
      within(e.condition, () => fit(e.then, want, start, what));
      fit(e.else, want, start, what);
      e.type = want;
    } else if (e.k === "match") {
      arms(e, value => fit(value, want, start, what));
      e.type = want;
    } else {
      const got = infer(e, want.k === "optional" ? want.of : want);
      if (same(got, want)) return;
      if (want.k === "optional" && got.k !== "optional") return fit(e, want.of, start, what);
      if (got.k === "num" && want.k === "num" && got.n === want.n && (isZero(e) || (start && isPlain(e)))) return;
      if (got.k === "nothing") fail(e.pos, "this gives nothing back");
      mismatch(e, what, want, got);
    }
  }
  /** The type of a value. `want` only helps to understand enum cases and `none`. */
  function infer(e: Expr, want?: Type): Type {
    const type = inferBare(e, want);
    if (type.k === "bad") silent();
    e.type = type;
    return type;
  }
  /** Like infer, for places where the value must exist. */
  function solid(e: Expr, want?: Type): Type {
    const type = infer(e, want);
    if (type.k === "nothing") fail(e.pos, "this gives nothing back");
    if (type.k === "optional") {
      const hint = e.k === "read" ? `write \`if let x = ${e.entity}[...] { }\`, and use \`x\`` : "write `if let x = ... { }`, and use `x`";
      fail(e.pos, "this can be `none`", hint);
    }
    return type;
  }
  function inferBare(e: Expr, want?: Type): Type {
    switch (e.k) {
      case "number":
        return num(1, e.unit ?? {});
      case "bool":
        return BOOL;
      case "none":
        return want ? { k: "optional", of: want } : fail(e.pos, "`none` of what?", "give the type: `var x: id<Player>? = none`");
      case "name":
        return nameType(e, want);
      case "vector": {
        const types = e.parts.map(part => solid(part));
        const leader = Math.max(
          0,
          e.parts.findIndex(part => !isZero(part)),
        );
        const first = types[leader]!;
        if (first.k !== "num" || first.n !== 1)
          return fail(e.parts[leader]!.pos, `a part of a vector is one number, but this is ${show(first)}`);
        e.parts.forEach((part, i) => {
          if (!same(types[i]!, first) && !isZero(part)) mismatch(part, "each part of this vector", first, types[i]!);
        });
        return num(e.parts.length === 2 ? 2 : 3, first.unit);
      }
      case "dot":
        return dotType(e);
      case "call":
        return callType(e);
      case "read": {
        if (!entity || !fn) fail(e.pos, fn ? "a top-level function cannot look at entities" : "this must be known before the game runs");
        const of = findEntity(e.entity, e.pos);
        fit(e.id, { k: "id", of: of.name }, false, `\`${of.name}[...]\``);
        return { k: "optional", of: { k: "entity", name: of.name, loop: false } };
      }
      case "new":
        return newType(e);
      case "unary": {
        const of = solid(e.of);
        if (e.op === "!") return of.k === "bool" ? of : fail(e.of.pos, `\`!\` needs true or false, but this is ${show(of)}`);
        return of.k === "num" ? of : fail(e.of.pos, `\`-\` needs a number or a vector, but this is ${show(of)}`);
      }
      case "binary":
        return binaryType(e);
      case "if": {
        const type = within(e.condition, () => solid(e.then, want));
        return agree([e.then, e.else], [type, solid(e.else, want ?? type)], "both sides of `if`");
      }
      case "match": {
        const types: Type[] = [];
        arms(e, value => types.push(solid(value, want ?? types[0])));
        return agree(
          e.arms.map(arm => arm.value),
          types,
          "every case of `match`",
        );
      }
    }
  }
  function agree(values: Expr[], types: Type[], what: string): Type {
    const leader = Math.max(
      0,
      values.findIndex(value => !isZero(value)),
    );
    const type = types[leader]!;
    values.forEach((value, i) => {
      if (
        !same(types[i]!, type) &&
        !(isZero(value) && type.k === "num" && types[i]!.k === "num" && (types[i] as typeof type).n === type.n)
      ) {
        mismatch(value, what, type, types[i]!);
      }
    });
    return type;
  }
  function nameType(e: Expr & { k: "name" }, want?: Type): Type {
    const isCase = want?.k === "enum" && casesOf(want.name).includes(e.name);
    const local = findLocal(e.name);
    if (local && !(isCase && !same(local.type, want))) {
      local.reads++;
      e.meaning = { k: "local", local };
      return local.type;
    }
    const field = fn && findField(e.name);
    if (field && !(isCase && field.type && !same(field.type, want))) {
      e.meaning = { k: "field" };
      return field.type ?? { k: "bad" };
    }
    if (isCase) {
      e.meaning = { k: "case" };
      return want;
    }
    if (entity && fn && SELF_NAMES.includes(e.name)) {
      if (e.name === "input" && !entity.controlled) {
        fail(
          e.pos,
          "`input` only exists in a `controlled` entity",
          `write \`entity ${entity.name}[${Math.min(entity.capacity, MAX_PLAYERS)}] controlled\``,
        );
      }
      e.meaning = { k: "builtin" };
      return SELF[e.name] ?? { k: "id", of: entity.name };
    }
    const top = tops.get(e.name);
    if (top?.k === "const") {
      e.meaning = { k: "const", item: top };
      return top.type ?? { k: "bad" };
    }
    if (broken.has(e.name)) silent();
    return unknownName(e, want);
  }
  function unknownName(e: Expr & { k: "name" }, want?: Type): never {
    const { name, pos } = e;
    const top = tops.get(name);
    if (UNITS.has(name)) fail(pos, `\`${name}\` is a unit`, `write it right after a number, like \`5${name}\` or \`5/${name}\``);
    if (name === "this" || name === "self") fail(pos, `there is no \`${name}\``, "write the name of the field alone");
    if (BUILTIN_FUNCTIONS.includes(name) || top?.k === "fn" || entity?.fns.some(f => f.name === name)) {
      fail(pos, `\`${name}\` is a function`, `call it: \`${name}(...)\``);
    }
    if (top) fail(pos, `\`${name}\` is ${kindOf(top)}, not a value`);
    if (findField(name))
      fail(
        pos,
        "a start value cannot use other fields",
        entity?.controlled ? "set it in `join`, or use a const" : "use a const, or give it when it is spawned",
      );
    if (SELF_NAMES.includes(name)) fail(pos, `\`${name}\` only exists in the functions of an entity`, fn ? "pass it as a parameter" : "");
    const owner = [...tops.values()].find(t => t.k === "enum" && t.cases.includes(name));
    const near = suggest(name, [...visibleNames(), ...(want?.k === "enum" ? casesOf(want.name) : [])]);
    if (want?.k === "enum") fail(pos, `${want.name} has no case \`${name}\``, near || `it has ${quote(casesOf(want.name))}`);
    if (owner)
      fail(
        pos,
        `\`${name}\` is a case of ${owner.name}, but that is not expected here`,
        `give the type: \`let x: ${owner.name} = ${name}\``,
      );
    return fail(pos, `nothing here is called \`${name}\``, near);
  }
  function casesOf(name: string): string[] {
    const item = tops.get(name);
    return item?.k === "enum" ? item.cases : [];
  }
  function dotType(e: Expr & { k: "dot" }): Type {
    if (e.of.k === "name" && !findLocal(e.of.name) && tops.get(e.of.name)?.k === "enum") {
      fail(e.of.pos, "write a case without its enum", `write \`${e.name}\``);
    }
    const of = solid(e.of);
    if (of.k === "num") {
      const parts = ["x", "y", "z"].slice(0, of.n);
      if (of.n === 1) fail(e.at, `a single number has no part \`${e.name}\``);
      return parts.includes(e.name) ? num(1, of.unit) : fail(e.at, `${show(of)} has no part \`${e.name}\``, `it has ${quote(parts)}`);
    }
    if (of.k === "struct" || of.k === "entity") {
      if (of.k === "entity" && e.name === "id") {
        return of.loop ? { k: "id", of: of.name } : fail(e.at, "this does not know its own id", "use the id it was found with");
      }
      const parts = partsOf(of.name);
      return (
        parts.get(e.name) ??
        fail(
          e.at,
          `${of.name} has no field \`${e.name}\``,
          suggest(e.name, parts.keys()) || (parts.size ? `it has ${quote([...parts.keys()])}` : ""),
        )
      );
    }
    if (of.k === "id") return fail(e.at, "an id has no fields", `write \`if let x = ${of.of}[...] { }\`, and use \`x.${e.name}\``);
    return fail(e.at, `${show(of)} has no part \`${e.name}\``);
  }
  function newType(e: Expr & { k: "new" }): Type {
    const item = tops.get(e.name);
    if (item?.k === "entity") fail(e.pos, "an entity is made with `spawn`", `write \`spawn ${e.name} { }\``);
    if (item?.k !== "struct" && item?.k !== "event" && e.name !== "Moved") {
      if (broken.has(e.name)) silent();
      const names = [...tops.values()].filter(t => t.k === "struct" || t.k === "event").map(t => t.name);
      fail(e.pos, item ? `\`${e.name}\` is not a struct` : `there is no struct called \`${e.name}\``, suggest(e.name, names));
    }
    const parts = partsOf(e.name);
    inits(e.name, e.fields, parts);
    const missing = [...parts.keys()].filter(name => !e.fields.some(f => f.name === name));
    if (missing.length) fail(e.pos, `${e.name} also needs ${quote(missing)}`);
    return { k: "struct", name: e.name };
  }
  function inits(of: string, fields: Init[], parts: ReadonlyMap<string, Type>): void {
    fields.forEach((field, i) => {
      const type = parts.get(field.name);
      if (!type)
        return fail(
          field.pos,
          `${of} has no field \`${field.name}\``,
          suggest(field.name, parts.keys()) || (parts.size ? `it has ${quote([...parts.keys()])}` : ""),
        );
      if (fields.findIndex(f => f.name === field.name) !== i) fail(field.pos, `\`${field.name}\` is given twice`);
      fit(field.value, type, true, `\`${field.name}\``);
    });
  }
  function arms(e: Expr & { k: "match" }, each: (value: Expr) => void): void {
    const of = solid(e.of);
    if (of.k !== "enum") return fail(e.of.pos, `\`match\` needs an enum, but this is ${show(of)}`);
    const cases = casesOf(of.name);
    const seen = new Set<string>();
    for (const arm of e.arms) {
      if (!cases.includes(arm.name))
        fail(arm.pos, `${of.name} has no case \`${arm.name}\``, suggest(arm.name, cases) || `it has ${quote(cases)}`);
      if (seen.has(arm.name)) fail(arm.pos, `\`${arm.name}\` is listed twice`);
      seen.add(arm.name);
      each(arm.value);
    }
    const missing = cases.filter(name => !seen.has(name));
    if (missing.length) fail(e.pos, `this \`match\` does not say what happens for ${quote(missing)}`);
  }
  function binaryType(e: Expr & { k: "binary" }): Type {
    const { op, left, right } = e;
    // In `allies == team` only the right side tells what `allies` is.
    const swap = (op === "==" || op === "!=") && left.k === "name" && !visibleNames().includes(left.name);
    const later = swap ? solid(right) : undefined;
    const a = solid(left, later);
    const b = later ?? solid(right, a);
    const wrong = (hint = "") => fail(e.at, `\`${op}\` cannot combine ${show(a)} and ${show(b)}`, hint);

    if (op === "&&" || op === "||") {
      if (a.k !== "bool") fail(left.pos, `\`${op}\` needs true or false on both sides, but this is ${show(a)}`);
      if (b.k !== "bool") fail(right.pos, `\`${op}\` needs true or false on both sides, but this is ${show(b)}`);
      return BOOL;
    }
    if (["==", "!=", "<", ">", "<=", ">="].includes(op)) {
      if (a.k === "num" && b.k === "num") {
        if (a.n > 1 || b.n > 1) fail(e.at, "vectors cannot be compared", "compare `length(...)`, or one part such as `.x`");
      } else if (op !== "==" && op !== "!=") fail(e.at, `\`${op}\` needs numbers, but these are ${show(a)} and ${show(b)}`);
      if (a.k === "struct" || a.k === "entity")
        fail(e.at, `${show(a)} cannot be compared as a whole`, a.k === "entity" ? "compare their ids" : "compare its fields");
      together(e, a, b);
      return BOOL;
    }
    if (a.k !== "num" || b.k !== "num") return wrong();
    if (op === "+" || op === "-") return together(e, a, b);
    if (op === "%") {
      if (a.n > 1 || b.n > 1) wrong("`%` needs single numbers");
      const divisor = known(right);
      if (typeof divisor === "number" && divisor <= 0) fail(right.pos, "the right side of `%` must be more than 0");
      return together(e, a, b);
    }
    if (op === "*") {
      if (a.n > 1 && b.n > 1) wrong("use `dot(a, b)` or `cross(a, b)`");
      return num(a.n > 1 ? a.n : b.n, combine(a.unit, b.unit, 1));
    }
    if (b.n > 1) wrong("nothing can be divided by a vector");
    if (known(right) === 0) fail(right.pos, "this divides by 0");
    return num(a.n, combine(a.unit, b.unit, -1));
  }
  /** Both sides must have the same type. */
  function together(e: Expr & { k: "binary" }, a: Type, b: Type): Type {
    if (same(a, b)) return a;
    if (a.k === "num" && b.k === "num" && a.n === b.n) {
      if (isZero(e.left)) return b;
      if (isZero(e.right)) return a;
      for (const [side, other] of [
        [e.right, a],
        [e.left, b],
      ] as const) {
        if (!isPlain(side)) continue;
        if (side.k === "number") mismatch(side, `this side of \`${e.op}\``, other, NUMBER);
        if (side.k === "vector") fit(side, other, false, "this vector");
      }
      if (forgotDt(a.unit, b.unit)) fail(e.at, `\`${e.op}\` cannot combine ${show(a)} and ${show(b)}`, "did you forget `* dt`?");
    }
    const numberAndVector = a.k === "num" && b.k === "num" && a.n !== b.n;
    return fail(
      e.at,
      `\`${e.op}\` cannot combine ${show(a)} and ${show(b)}`,
      numberAndVector ? "write a vector on both sides, like `(0m, 1m, 0m)`" : "",
    );
  }

  // ---- calls ----

  function count(e: Expr & { k: "call" }, params: readonly string[]): void {
    if (e.args.length === params.length) return;
    const shape = `${e.name}(${params.join(", ")})`;
    const extra = e.args[params.length];
    const needs = params.length === 0 ? "takes no values" : `needs ${params.length} value${params.length === 1 ? "" : "s"}`;
    fail(extra?.pos ?? e.pos, `\`${e.name}\` ${needs}, but got ${e.args.length}`, `write \`${shape}\``);
  }
  function callType(e: Expr & { k: "call" }): Type {
    const own = entity?.fns.find(f => f.name === e.name && !f.handles);
    const top = tops.get(e.name);
    const target = own ?? (top?.k === "fn" ? top : undefined);
    if (target) {
      if (!fn) fail(e.pos, "this must be known before the game runs", "a function cannot be used here");
      if (own && ENGINE_FUNCTIONS[e.name]) fail(e.pos, `\`${e.name}\` is called by the engine`, "put the shared part in another function");
      count(
        e,
        target.params.map(p => p.name),
      );
      e.args.forEach((arg, i) =>
        fit(arg, target.params[i]!.local?.type ?? { k: "bad" }, true, `\`${target.params[i]!.name}\` of \`${e.name}\``),
      );
      e.target = target;
      fn?.calls.push({ to: target, pos: e.pos });
      return target.resultType;
    }
    const fixed = FIXED[e.name];
    if (fixed) {
      const world = [...tops.values()].find(t => t.k === "enum" && t.blocks);
      const own = (type: Type): Type => (type === KIND ? { k: "enum", name: world?.name ?? silent() } : type);
      if (!world && [...fixed.params.map(([, type]) => type), fixed.result].includes(KIND))
        fail(e.pos, `\`${e.name}\` needs a \`blocks\` in this game`);
      if (fixed.needs === "column" && !fn?.fills) fail(e.pos, `\`${e.name}\` only works in the \`column\` of \`blocks\``);
      if (fixed.needs && fixed.needs !== "column" && !entity) fail(e.pos, `\`${e.name}\` only works in an entity`);
      if (fixed.needs === "change") changesWorld(e.pos, "the blocks");
      if (fixed.needs === "view" && fn) {
        if (fn.name === "update" || fn.name === "join" || fn.handles) fail(e.pos, `\`${e.name}\` only works in \`view\``);
        fn.draws = true;
      }
      count(
        e,
        fixed.params.map(([name]) => name),
      );
      e.args.forEach((arg, i) => fit(arg, own(fixed.params[i]![1]), true, `\`${fixed.params[i]![0]}\` of \`${e.name}\``));
      return own(fixed.result);
    }
    const generic = GENERIC[e.name];
    if (generic) {
      count(e, generic.params);
      return genericType(e, generic.vector);
    }
    if (broken.has(e.name)) silent();
    if (top)
      fail(
        e.pos,
        `\`${e.name}\` is not a function`,
        top.k === "struct" || top.k === "event" || top.k === "entity" ? `write \`${e.name} { }\`` : "",
      );
    if (findLocal(e.name) || (fn && findField(e.name))) fail(e.pos, `\`${e.name}\` is not a function`);
    const names = [
      ...BUILTIN_FUNCTIONS,
      ...(entity?.fns.map(f => f.name) ?? []),
      ...[...tops.values()].filter(t => t.k === "fn").map(t => t.name),
    ];
    return fail(e.pos, `there is no function called \`${e.name}\``, suggest(e.name, names));
  }
  function genericType(e: Expr & { k: "call" }, vector: "never" | "always" | "either"): Type {
    // The last value of `approach` is a plain distance, all others have the same type.
    const alike = e.name === "approach" ? e.args.slice(0, 2) : e.args;
    const types = alike.map(arg => solid(arg));
    alike.forEach((arg, i) => {
      const type = types[i]!;
      if (type.k !== "num")
        fail(arg.pos, `\`${e.name}\` needs ${vector === "always" ? "a vector" : "a number"}, but this is ${show(type)}`);
      else if (vector === "never" && type.n > 1) fail(arg.pos, `\`${e.name}\` needs a single number, but this is ${show(type)}`);
      else if (vector === "always" && type.n === 1) fail(arg.pos, `\`${e.name}\` needs a vector, but this is ${show(type)}`);
    });
    const leader = Math.max(
      0,
      alike.findIndex(arg => !isPlain(arg)),
    );
    const type = types[leader]!;
    if (type.k !== "num") return silent();
    if (e.name === "dot" || e.name === "cross") {
      const [a, b] = types;
      if (e.name === "cross") alike.forEach((arg, i) => (types[i] as typeof type).n === 3 || fail(arg.pos, "`cross` needs two vec3"));
      if (a?.k !== "num" || b?.k !== "num" || a.n !== b.n) return fail(e.args[1]!.pos, "`dot` needs two vectors of the same size");
      return num(e.name === "cross" ? 3 : 1, combine(a.unit, b.unit, 1));
    }
    alike.forEach((arg, i) => {
      if (i !== leader) fit(arg, type, true, `every value of \`${e.name}\``);
    });
    if (e.name === "approach") fit(e.args[2]!, num(1, type.unit), true, "`step` of `approach`");
    if (e.name === "length") return num(1, type.unit);
    return e.name === "normalize" ? num(type.n) : type;
  }

  // ---- statements ----

  /** Runs `body` in a new scope, with the name from `if let` when there is one. */
  function within<T>(condition: Condition, body: () => T): T {
    let bound: Type | undefined;
    if (condition.k === "test") {
      const type = solid(condition.value);
      if (type.k !== "bool") fail(condition.value.pos, `\`if\` needs true or false, but this is ${show(type)}`);
    } else {
      const type = infer(condition.value);
      if (type.k !== "optional") fail(condition.value.pos, `this is ${show(type)}, which is never \`none\``, "use a plain `let`");
      else bound = type.of;
    }
    scopes.push(new Map());
    try {
      if (condition.k === "let") condition.local = declare(condition.name, condition.pos, bound!, "binding");
      return body();
    } finally {
      scopes.pop();
    }
  }
  /** Checks every statement and says how the block ends. */
  function block(body: Statement[], names: () => void = () => {}): Flow {
    const scope = new Map<string, Local>();
    scopes.push(scope);
    names();
    const before = failures;
    let flow: Flow = "next";
    body.forEach((s, i) => {
      if (flow !== "next" && i > 0) {
        const previous = body[i - 1]!;
        if (["return", "break", "continue", "if"].includes(previous.k))
          attempt(() => fail(s.pos, "this can never run", "everything above it leaves first"));
        if (body[i + 1]) return;
      }
      const end = attempt(() => statement(s));
      if (end && end !== "next") flow = end;
    });
    // After a mistake, a name may look unused only because its use was not understood.
    if (failures === before) {
      for (const local of scope.values()) {
        if (local.reads > 0 || (local.kind !== "let" && local.kind !== "var")) continue;
        report(new Mistake(local.pos, `\`${local.name}\` is never used`, "remove it"));
      }
    }
    scopes.pop();
    return flow;
  }
  function changesWorld(pos: number, what: string): void {
    if (fn?.name === "view" && entity) fail(pos, `nothing can change in \`view\``, "move this to `update`");
    if (!entity) fail(pos, `${what} only works in an entity`);
    fn!.changes = true;
  }
  /** The type of something that is about to change. */
  function targetType(e: Expr): Type {
    if (e.k === "name") {
      const local = findLocal(e.name);
      const field = findField(e.name);
      if (local) {
        if (local.type.k === "bad") silent();
        if (local.kind === "loop" || local.kind === "binding") fail(e.pos, `\`${e.name}\` cannot change`);
        if (local.kind !== "var")
          fail(e.pos, `\`${e.name}\` cannot change`, local.kind === "let" ? "make it with `var`" : "copy it with `var`");
        e.meaning = { k: "local", local };
        local.changed = true;
        return (e.type = local.type);
      }
      if (field) {
        changesWorld(e.pos, "this");
        e.meaning = { k: "field" };
        if (!field.type || field.type.k === "bad") return silent();
        return (e.type = field.type);
      }
      infer(e);
      return fail(e.pos, `\`${e.name}\` cannot change`, e.meaning?.k === "const" ? "it is a const" : "it comes from the engine");
    }
    if (e.k !== "dot") return fail(e.pos, "only a field or a `var` can change");
    let root: Expr = e;
    while (root.k === "dot") root = root.of;
    const other = root.k === "name" ? findLocal(root.name)?.type : undefined;
    if (root.k === "read" || other?.k === "entity") {
      const to = root.k === "name" && other?.k === "entity" && other.loop ? `${root.name}.id` : "its id";
      fail(e.pos, "an entity can only change its own fields", `send an event instead: \`send Event { } to ${to}\``);
    }
    if (root.k !== "name") fail(e.pos, "only a field or a `var` can change");
    const of = targetType(e.of);
    e.of.type = of;
    return (e.type = dotPart(e, of));
  }
  /** Like dotType, without counting the start as read. */
  function dotPart(e: Expr & { k: "dot" }, of: Type): Type {
    const root: Expr = e.of;
    let local: Local | undefined;
    for (let at: Expr = root; ; at = at.of) {
      if (at.k === "name" && at.meaning?.k === "local") local = at.meaning.local;
      if (at.k !== "dot") break;
    }
    const reads = local?.reads;
    if (of.k === "optional") fail(e.pos, "this can be `none`", "write `if let x = ... { }`, and use `x`");
    const type = dotType(e);
    if (local && reads !== undefined) local.reads = reads;
    return type;
  }
  function assign(s: Statement & { k: "assign" }): void {
    const type = targetType(s.target);
    const what = s.target.k === "name" || s.target.k === "dot" ? `\`${s.target.name}\`` : "this";
    if (s.op === "=") return fit(s.value, type, false, what);
    if (type.k !== "num") return fail(s.at, `\`${s.op}\` needs a number or a vector, but ${what} is ${show(type)}`);
    if (s.op === "+=" || s.op === "-=") return fit(s.value, type, false, what);
    const by = solid(s.value);
    if (by.k !== "num" || by.n !== 1 || !sameUnit(by.unit, {}))
      fail(s.value.pos, `\`${s.op}\` needs a plain number, but this is ${show(by)}`);
    if (s.op === "/=" && known(s.value) === 0) fail(s.value.pos, "this divides by 0");
  }
  function statement(s: Statement): Flow {
    switch (s.k) {
      case "let": {
        let type: Type = { k: "bad" };
        attempt(() => {
          if (s.declared) {
            const declared = resolve(s.declared);
            type = declared;
            fit(s.value, declared, true, `\`${s.name}\``);
          } else {
            const found = infer(s.value);
            if (found.k === "nothing") fail(s.value.pos, "this gives nothing back");
            type = found;
          }
        });
        s.local = declare(s.name, s.at, type, s.mutable ? "var" : "let");
        return "next";
      }
      case "assign":
        return (assign(s), "next");
      case "call": {
        if (s.call.k !== "call") return "next";
        const type = infer(s.call);
        if (type.k !== "nothing" && !s.call.target) fail(s.pos, `the result of \`${s.call.name}\` is not used`);
        return "next";
      }
      case "if": {
        let then = "next" as Flow;
        const understood = attempt(() => {
          within(s.condition, () => (then = block(s.then)));
          return true;
        });
        // The body is still worth checking when only the condition was wrong.
        if (!understood && s.condition.k === "test") then = block(s.then);
        const other = s.else ? block(s.else) : "next";
        if (then === "next" || other === "next") return "next";
        return then === "return" && other === "return" ? "return" : "jump";
      }
      case "each": {
        if (!entity) fail(s.pos, "a top-level function cannot look at entities");
        const of = attempt(() => findEntity(s.entity, s.entityAt));
        loops++;
        block(s.body, () => (s.local = declare(s.name, s.at, of ? { k: "entity", name: of.name, loop: true } : { k: "bad" }, "loop")));
        loops--;
        return "next";
      }
      case "count": {
        attempt(() => bounds(s.from, s.to));
        loops++;
        block(s.body, () => (s.local = declare(s.name, s.at, NUMBER, "loop")));
        loops--;
        return "next";
      }
      case "return": {
        const type = fn!.resultType;
        if (type.k === "nothing" && s.value)
          fail(
            s.value.pos,
            `\`${showName(fn!)}\` gives nothing back`,
            fn!.owner && (ENGINE_FUNCTIONS[fn!.name] || fn!.handles) ? "" : `add a result type: \`${fn!.name}(...): type\``,
          );
        if (type.k !== "nothing" && !s.value)
          report(new Mistake(s.pos, `\`return\` needs a value, because \`${fn!.name}\` gives ${show(type)}`));
        // Even a wrong value ends the function, so report it here and go on.
        if (s.value) attempt(() => fit(s.value!, type, false, `the result of \`${fn!.name}\``));
        return "return";
      }
      case "break":
      case "continue": {
        if (loops === 0) fail(s.pos, `\`${s.k}\` only works in a loop`);
        return "jump";
      }
      case "remove":
        return (changesWorld(s.pos, "`remove`"), "next");
      case "send":
        return (send(s), "next");
      case "spawn": {
        changesWorld(s.pos, "`spawn`");
        if (s.value.k !== "new") return "next";
        const of = findEntity(s.value.name, s.value.pos);
        if (of.controlled) fail(s.value.pos, `${of.name} is \`controlled\`, so it appears when a player joins`);
        inits(of.name, s.value.fields, partsOf(of.name));
        s.value.type = { k: "entity", name: of.name, loop: false };
        return "next";
      }
    }
  }
  function bounds(from: Expr, to: Expr): void {
    for (const e of [from, to]) {
      fit(e, NUMBER, false, "a count");
      const value = known(e);
      if (typeof value === "number" && !Number.isInteger(value)) fail(e.pos, "a count needs whole numbers");
      if (typeof value === "number" && Math.abs(value) > MAX_ROUNDS) fail(e.pos, `a loop can go round at most ${MAX_ROUNDS} times`);
    }
  }
  function send(s: Statement & { k: "send" }): void {
    changesWorld(s.pos, "`send`");
    if (s.event.k !== "new") return;
    const item = tops.get(s.event.name);
    if (item?.k !== "event") {
      if (broken.has(s.event.name)) silent();
      const events = [...tops.values()].filter(t => t.k === "event").map(t => t.name);
      fail(
        s.event.pos,
        item ? `\`${s.event.name}\` is not an event` : `there is no event called \`${s.event.name}\``,
        suggest(s.event.name, events),
      );
    }
    attempt(() => infer(s.event));
    const target = solid(s.target);
    if (target.k !== "id") return mismatch(s.target, "`to`", { k: "id", of: target.k === "entity" ? target.name : "..." }, target);
    const to = findEntity(target.of, s.target.pos);
    const name = s.event.name;
    if (!to.fns.some(f => f.handles === name))
      fail(s.event.pos, `${to.name} has no \`on ${name}\``, `add \`on ${name}(it) { }\` to ${to.name}`);
    s.entity = to.name;
  }
  const showName = (f: FnItem) => (f.fills ? "column" : f.handles ? `on ${f.handles}` : f.name);

  // ---- values known before the game runs ----

  const evaluating = new Set<ConstItem>();
  function known(e: Expr): Value | undefined {
    try {
      return evaluate(e, new Map());
    } catch (error) {
      if (error instanceof Mistake) return undefined;
      throw error;
    }
  }
  function evaluate(e: Expr, env: ReadonlyMap<Local, number>): Value {
    const unknown = (): never => fail(e.pos, "this must be known before the game runs");
    const number = (of: Expr): number => {
      const value = evaluate(of, env);
      return typeof value === "number" ? value : unknown();
    };
    switch (e.k) {
      case "number":
        return Number(e.text);
      case "bool":
        return e.value;
      case "none":
        return "none";
      case "new":
        return new Map(e.fields.map(f => [f.name, evaluate(f.value, env)]));
      case "vector":
        return e.parts.map(number);
      case "name": {
        if (e.meaning?.k === "case") return e.name;
        if (e.meaning?.k === "local") return env.get(e.meaning.local) ?? unknown();
        if (e.meaning?.k !== "const") return unknown();
        const item = e.meaning.item;
        if (evaluating.has(item)) return fail(e.pos, `\`${item.name}\` depends on itself`);
        evaluating.add(item);
        try {
          return evaluate(item.value, env);
        } finally {
          evaluating.delete(item);
        }
      }
      case "dot": {
        const of = evaluate(e.of, env);
        if (Array.isArray(of)) return of["xyz".indexOf(e.name)] ?? unknown();
        return of instanceof Map ? ((of.get(e.name) as Value | undefined) ?? unknown()) : unknown();
      }
      case "unary": {
        const of = evaluate(e.of, env);
        if (typeof of === "boolean") return !of;
        return typeof of === "number" ? -of : Array.isArray(of) ? of.map(x => -x) : unknown();
      }
      case "binary":
        return calculate(e, evaluate(e.left, env), evaluate(e.right, env)) ?? unknown();
      case "if": {
        if (e.condition.k !== "test") return unknown();
        return evaluate(evaluate(e.condition.value, env) ? e.then : e.else, env);
      }
      case "match": {
        const of = evaluate(e.of, env);
        return evaluate(e.arms.find(arm => arm.name === of)?.value ?? unknown(), env);
      }
      case "call": {
        if (["length", "normalize", "dot", "cross", "approach", "aim"].includes(e.name)) return vectorCall(e, env) ?? unknown();
        const args = e.args.map(number);
        const [a = 0, b = 0, c = 0] = args;
        switch (e.name) {
          case "abs":
            return Math.abs(a);
          case "floor":
            return Math.floor(a);
          case "sqrt":
            return Math.sqrt(a);
          case "sin":
            return Math.sin(a);
          case "cos":
            return Math.cos(a);
          case "min":
            return Math.min(a, b);
          case "max":
            return Math.max(a, b);
          case "clamp":
            return Math.max(b, Math.min(c, a));
          default:
            return unknown();
        }
      }
      default:
        return unknown();
    }
  }
  function vectorCall(e: Expr & { k: "call" }, env: ReadonlyMap<Local, number>): Value | undefined {
    const [a, b] = e.args.map(arg => evaluate(arg, env));
    if (e.name === "aim" && typeof a === "number" && typeof b === "number")
      return [-Math.sin(a) * Math.cos(b), Math.sin(b), -Math.cos(a) * Math.cos(b)];
    if (!Array.isArray(a)) return undefined;
    const size = Math.hypot(...a);
    if (e.name === "length") return size;
    if (e.name === "normalize") return a.map(x => (size > 1e-6 ? x / size : 0));
    if (!Array.isArray(b)) return undefined;
    if (e.name === "dot") return a.reduce((sum, x, i) => sum + x * b[i]!, 0);
    if (e.name === "cross") return [a[1]! * b[2]! - a[2]! * b[1]!, a[2]! * b[0]! - a[0]! * b[2]!, a[0]! * b[1]! - a[1]! * b[0]!];
    return undefined;
  }
  function calculate(e: Expr & { k: "binary" }, a: Value, b: Value): Value | undefined {
    if (typeof a === "boolean" && typeof b === "boolean") {
      return e.op === "&&" ? a && b : e.op === "||" ? a || b : e.op === "==" ? a === b : e.op === "!=" ? a !== b : undefined;
    }
    if (typeof a === "string") return e.op === "==" ? a === b : e.op === "!=" ? a !== b : undefined;
    if (typeof a === "number" && typeof b === "number") {
      switch (e.op) {
        case "==":
          return a === b;
        case "!=":
          return a !== b;
        case "<":
          return a < b;
        case ">":
          return a > b;
        case "<=":
          return a <= b;
        case ">=":
          return a >= b;
      }
    }
    const one = (x: number, y: number): number => {
      if ((e.op === "/" || e.op === "%") && y === 0) return fail(e.right.pos, "this divides by 0");
      switch (e.op) {
        case "+":
          return x + y;
        case "-":
          return x - y;
        case "*":
          return x * y;
        case "/":
          return x / y;
        default:
          return ((x % y) + y) % y;
      }
    };
    if (typeof a === "number" && typeof b === "number") return one(a, b);
    if (Array.isArray(a) && Array.isArray(b)) return a.map((x, i) => one(x, b[i]!));
    if (Array.isArray(a) && typeof b === "number") return a.map(x => one(x, b));
    if (typeof a === "number" && Array.isArray(b)) return b.map(y => one(a, y));
    return undefined;
  }

  // ---- top level ----

  function collect(): void {
    let scene: Item | undefined;
    let world: Item | undefined;
    let controls: Item | undefined;
    for (const item of items) {
      source = item.source;
      attempt(() => {
        const before = tops.get(item.name);
        if (before) fail(item.pos, `\`${item.name}\` already exists`, `it is ${kindOf(before)} ${place(before)}`);
        tops.set(item.name, item);
        if (UNITS.has(item.name)) fail(item.pos, `\`${item.name}\` is a unit and cannot be a name`);
        if (TAKEN_TOP.includes(item.name)) fail(item.pos, `\`${item.name}\` is used by the engine`, "pick another name");
        if (BUILTIN_FUNCTIONS.includes(item.name) || BUILTIN_TYPES.includes(item.name))
          fail(item.pos, `\`${item.name}\` is already built in`, "pick another name");
        if (item.k === "scene") {
          if (scene) fail(item.pos, "there can only be one scene for now", `the other one is ${place(scene)}`);
          scene = item;
        }
        if (item.k === "controls") {
          if (controls) fail(item.pos, "there can only be one `controls`", `the other one is ${place(controls)}`);
          controls = item;
          const known = item.buttons.find(b => BUILTIN_STRUCTS["input"]!.has(b.name));
          if (known) fail(item.pos, `\`${known.name}\` is already in \`input\``, "pick another name for the button");
        }
        if (item.k === "enum" && item.blocks) {
          if (world) fail(item.pos, "there can only be one `blocks`", `the other one is ${place(world)}`);
          world = item;
        }
      });
    }
  }
  /** Types of consts, fields, parameters and results, which other items need. */
  function declareAll(): void {
    for (const item of items) {
      source = item.source;
      if (item.k === "const") item.type = attempt(() => resolve(item.declared)) ?? { k: "bad" };
      if (item.k === "struct" || item.k === "event") fieldTypes(item.fields, item.name);
      if (item.k === "fn") signature(item);
      if (item.k === "enum" && item.blocks) {
        const { column } = item.blocks;
        signature(column);
        const right = column.params.length === 2 && column.params.every(p => p.local && same(p.local.type, NUMBER)) && !column.result;
        if (!right) attempt(() => fail(column.pos, "the engine calls `column`, so it must be `column(x: number, z: number)`"));
      }
      if (item.k === "entity") {
        fieldTypes(item.fields, item.name);
        const names = new Map<string, string>(item.fields.map(f => [f.name, "a field"]));
        for (const f of item.fields) attempt(() => checkMember(f.name, f.pos));
        for (const f of item.fns) {
          signature(f);
          attempt(() => {
            if (names.has(f.name))
              fail(
                f.pos,
                f.handles ? `\`on ${f.handles}\` is here twice` : `\`${f.name}\` is already ${names.get(f.name)} of ${item.name}`,
              );
            names.set(f.name, "a function");
            if (!f.handles) checkMember(f.name, f.pos);
            if (!f.handles && BUILTIN_FUNCTIONS.includes(f.name)) fail(f.pos, `\`${f.name}\` is already built in`, "pick another name");
            checkEngineFunction(f, item);
          });
        }
      }
    }
  }
  function checkMember(name: string, pos: number): void {
    if (UNITS.has(name)) fail(pos, `\`${name}\` is a unit and cannot be a name`);
    if (SELF_NAMES.includes(name)) fail(pos, `\`${name}\` is already built in`, "pick another name");
    if (TAKEN_MEMBERS.includes(name) || name.startsWith("on_")) fail(pos, `\`${name}\` is used by the engine`, "pick another name");
    const top = tops.get(name);
    if (top) fail(pos, `\`${name}\` is already ${kindOf(top)}, ${place(top)}`, "pick another name");
  }
  function checkEngineFunction(f: FnItem, owner: EntityItem): void {
    if (f.handles) {
      if (tops.get(f.handles)?.k !== "event") {
        if (broken.has(f.handles)) return;
        const events = [...tops.values()].filter(t => t.k === "event").map(t => t.name);
        fail(f.pos, `there is no event called \`${f.handles}\``, suggest(f.handles, events));
      }
      if (f.result) fail(f.result.pos, "`on` gives nothing back");
      return;
    }
    const shape = ENGINE_FUNCTIONS[f.name];
    if (!shape) return;
    const types = f.params.map(p => p.local?.type);
    const right = f.name === "update" ? types.length === 1 && types[0] !== undefined && same(types[0], SECONDS) : types.length === 0;
    if (!right || f.result) fail(f.pos, `the engine calls \`${f.name}\`, so it must be \`${shape}\``);
    if (f.name === "join" && !owner.controlled)
      fail(f.pos, "`join` only works in a `controlled` entity", "use start values, or set fields where it is spawned");
  }
  function signature(f: FnItem): void {
    if (f.result) f.resultType = attempt(() => resolve(f.result!)) ?? { k: "bad" };
    for (const p of f.params) {
      const type = attempt(() => (f.handles && tops.get(f.handles)?.k !== "event" ? silent() : resolve(p.declared))) ?? {
        k: "bad" as const,
      };
      p.local = { name: p.name, pos: p.pos, type, kind: "parameter", plain: false, reads: 0, changed: false, zig: p.name };
    }
  }
  function fieldTypes(fields: FieldNode[], owner: string): void {
    fields.forEach((field, i) => {
      field.type = { k: "bad" };
      attempt(() => {
        const type = resolve(field.declared);
        if (fields.findIndex(f => f.name === field.name) !== i) fail(field.pos, `\`${field.name}\` is in ${owner} twice`);
        if (type.k === "optional" && type.of.k !== "id")
          fail(field.declared.pos, "in a field, only an id can be optional", "keep a bool next to it");
        field.type = type;
      });
    });
  }
  /** The bytes a value takes in memory. A struct cannot contain itself. */
  function measure(type: Type, pos: number, inside: string[] = []): { size: number; align: number } {
    switch (type.k) {
      case "num":
        return { size: type.n * 4, align: 4 };
      case "bool":
      case "enum":
        return { size: 1, align: 1 };
      case "struct": {
        if (inside.includes(type.name)) fail(pos, `\`${type.name}\` would contain itself`);
        const parts = [...partsOf(type.name).values()].map(part => measure(part, pos, [...inside, type.name]));
        const align = Math.max(1, ...parts.map(part => part.align));
        const up = (n: number, to: number) => Math.ceil(n / to) * to;
        return {
          align,
          size: up(
            parts.reduce((sum, part) => up(sum, part.align) + part.size, 0),
            align,
          ),
        };
      }
      case "id":
        return { size: 4, align: 2 };
      case "optional":
        return measure(type.of, pos, inside);
      default:
        return silent();
    }
  }
  function checkStruct(item: StructItem): void {
    attempt(() => {
      const { size } = measure({ k: "struct", name: item.name }, item.pos);
      if (item.k === "event" && size > MAX_EVENT_BYTES)
        fail(
          item.pos,
          `an event holds at most ${MAX_EVENT_BYTES} bytes, but this has ${size}`,
          "a number takes 4, a vec3 takes 12, an id takes 4",
        );
    });
  }
  /** Every place of every entity is sent, also the empty ones. */
  function checkNetwork(): void {
    const sizes = items.flatMap(item => {
      if (item.k !== "entity") return [];
      const each = item.fields.reduce((sum, f) => sum + (f.local ? 0 : measure(f.type!, f.pos).size), 3);
      return [{ item, size: each * item.capacity }];
    });
    const total = sizes.reduce((sum, { size }) => sum + size, 0);
    if (total <= MAX_MESSAGE) return;
    const biggest = sizes.reduce((a, b) => (b.size > a.size ? b : a));
    source = biggest.item.source;
    attempt(() =>
      fail(
        biggest.item.pos,
        `all entities together take ${total} bytes on the network, but ${MAX_MESSAGE} fit. The biggest is \`${biggest.item.name}\`, with ${biggest.size}`,
        `allow fewer, like \`${biggest.item.name}[${Math.max(1, Math.floor(biggest.item.capacity / 4))}]\`, or put \`local\` before fields that others need not know`,
      ),
    );
  }
  function checkConst(item: ConstItem): void {
    attempt(() => {
      fit(item.value, item.type ?? { k: "bad" }, true, `\`${item.name}\``);
    });
  }
  function checkKnown(e: Expr, item?: ConstItem): void {
    if (item) evaluating.add(item);
    attempt(() => evaluate(e, new Map()));
    if (item) evaluating.delete(item);
  }
  function checkFn(item: FnItem): void {
    fn = item;
    entity = item.owner;
    scopes = [];
    loops = 0;
    const flow = block(item.body, () => {
      for (const p of item.params) {
        attempt(() => checkNew(p.name, p.pos));
        scopes.at(-1)!.set(p.name, p.local!);
      }
    });
    if (item.resultType.k !== "nothing" && flow !== "return") {
      report(
        new Mistake(
          item.end,
          `\`${item.name}\` can end without giving ${item.resultType.k === "bad" ? "a value" : show(item.resultType)}`,
          "every path needs a `return`",
        ),
      );
    }
    fn = entity = undefined;
  }
  function checkBlocks(world: World): void {
    scopes = [new Map()];
    attempt(() => fit(world.size, V3, true, "`size`"));
    for (const kind of world.kinds) {
      attempt(() => fit(kind.color, V3, true, "`color`"));
      if (kind.glow) attempt(() => fit(kind.glow!, NUMBER, true, "`glow`"));
    }
    if (failures === 0) {
      attempt(() => {
        const size = evaluate(world.size, new Map());
        if (!Array.isArray(size) || size.some(n => n < 32 || n > 256 || n % 32 !== 0))
          return fail(world.size.pos, "each part of `size` must be 32, 64, 96 and so on, up to 256");
        if (size.reduce((a, b) => a * b, 1) > MAX_CELLS) fail(world.size.pos, `a world can have at most ${MAX_CELLS} places`);
        world.cells = size;
      });
      for (const kind of world.kinds)
        attempt(
          () =>
            (kind.value = {
              color: evaluate(kind.color, new Map()) as number[],
              glow: kind.glow ? Number(evaluate(kind.glow, new Map())) : 0,
            }),
        );
    }
    checkFn(world.column);
  }
  function checkScene(item: SceneItem): void {
    let rounds = 0;
    const read = (steps: SceneStep[]): void => {
      scopes.push(new Map());
      for (const step of steps) {
        attempt(() => {
          if (step.k === "place") fit(step.position, M3, true, "`place`");
          else if (step.k === "block") {
            fit(step.center, M3, true, "`block`");
            fit(step.size, M3, true, "`size`");
            fit(step.color, V3, true, "`color`");
          } else {
            bounds(step.from, step.to);
            scopes.push(new Map());
            step.local = declare(step.name, step.at, NUMBER, "loop", true);
            read(step.body);
            scopes.pop();
          }
        });
      }
      scopes.pop();
    };
    const run = (steps: SceneStep[], env: ReadonlyMap<Local, number>): void => {
      const vector = (e: Expr): number[] => {
        const value = evaluate(e, env);
        return Array.isArray(value) ? value : fail(e.pos, "this must be known before the game runs");
      };
      for (const step of steps) {
        if (++rounds > MAX_BLOCKS) fail(step.pos, `a scene can have at most ${MAX_BLOCKS} blocks`);
        if (step.k === "place") item.places.push(vector(step.position));
        else if (step.k === "block") item.blocks.push({ center: vector(step.center), size: vector(step.size), color: vector(step.color) });
        else {
          const [from, to] = [evaluate(step.from, env), evaluate(step.to, env)];
          for (let i = Number(from); i < Number(to); i++) run(step.body, new Map([...env, [step.local!, i]]));
        }
      }
    };
    const before = failures;
    scopes = [];
    read(item.steps);
    if (failures === before) attempt(() => run(item.steps, new Map()));
  }
  /** What a function does, it also does through the functions it calls. */
  function checkCalls(): void {
    const all = items.flatMap(item =>
      item.k === "fn" ? [item] : item.k === "enum" && item.blocks ? [item.blocks.column] : item.k === "entity" ? item.fns : [],
    );
    for (let again = true; again;) {
      again = false;
      for (const f of all) {
        for (const { to } of f.calls) {
          if ((to.changes && !f.changes) || (to.draws && !f.draws)) again = true;
          f.changes ||= to.changes;
          f.draws ||= to.draws;
        }
      }
    }
    const done = new Set<FnItem>();
    const visit = (f: FnItem, path: FnItem[]): void => {
      if (done.has(f)) return;
      for (const call of f.calls) {
        const start = [...path, f].indexOf(call.to);
        source = f.source;
        if (start < 0) visit(call.to, [...path, f]);
        else
          attempt(() =>
            fail(
              call.pos,
              `\`${call.to.name}\` ends up calling itself`,
              [...[...path, f].slice(start), call.to].map(x => x.name).join(" → "),
            ),
          );
      }
      done.add(f);
    };
    for (const f of all) {
      visit(f, []);
      source = f.source;
      const engine = f.owner && (ENGINE_FUNCTIONS[f.name] || f.handles);
      for (const call of f.calls) {
        if (engine && f.name === "view" && call.to.changes)
          attempt(() => fail(call.pos, `\`${call.to.name}\` changes something, so \`view\` cannot call it`));
        if (engine && f.name !== "view" && call.to.draws)
          attempt(() => fail(call.pos, `\`${call.to.name}\` draws, so only \`view\` can call it`));
      }
    }
  }

  collect();
  declareAll();
  for (const item of items) {
    source = item.source;
    if (item.k === "struct" || item.k === "event") checkStruct(item);
    if (item.k === "const") checkConst(item);
    if (item.k === "fn") checkFn(item);
    if (item.k === "scene") checkScene(item);
    if (item.k === "enum" && item.blocks) checkBlocks(item.blocks);
    if (item.k === "entity") {
      entity = item;
      for (const field of item.fields) {
        if (field.value) attempt(() => fit(field.value!, field.type ?? { k: "bad" }, true, `\`${field.name}\``));
      }
      for (const f of item.fns) checkFn(f);
    }
  }
  if (failures > 0 && reported.length === 0 && broken.size === 0) throw new Error("a mistake was found but not reported");
  if (failures === 0) {
    checkNetwork();
    checkCalls();
    for (const item of items) {
      source = item.source;
      if (item.k === "const") checkKnown(item.value, item);
      if (item.k === "entity") for (const field of item.fields) if (field.value) checkKnown(field.value);
    }
  }
  return reported;
}
