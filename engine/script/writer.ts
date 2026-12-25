// Writes readable Zig for a checked program.
import { MAX_KEYS } from "./limits.ts";
import type {
  Button,
  ConstItem,
  ControlsItem,
  EntityItem,
  Expr,
  FieldNode,
  FnItem,
  Init,
  Item,
  Local,
  SceneItem,
  Statement,
  StructItem,
  Type,
  World,
} from "./ast.ts";

const HEADER = (from: string) => `// Made from ${from}. Changes here are lost.\n`;
const KEYWORDS = new Set(
  (
    "addrspace align allowzero and anyframe anytype asm break callconv catch comptime const continue defer else enum errdefer error export extern fn for if " +
    "inline linksection noalias noinline nosuspend opaque or orelse packed pub resume return struct suspend switch test threadlocal try union " +
    "unreachable var volatile while"
  ).split(" "),
);
const PRIMITIVES = new Set(
  (
    "bool void type noreturn anyerror anyopaque comptime_int comptime_float isize usize true false null undefined " +
    "c_char c_short c_ushort c_int c_uint c_long c_ulong c_longlong c_ulonglong c_longdouble"
  ).split(" "),
);
/** Names that mean something else inside generated functions. */
const TAKEN = ["kit", "g", "self", "c", "capacity", "controlled", "local_fields", "angle_fields"];
const STRENGTH: Readonly<Record<string, number>> = {
  "||": 1,
  "&&": 2,
  "==": 3,
  "!=": 3,
  "<": 3,
  ">": 3,
  "<=": 3,
  ">=": 3,
  "+": 4,
  "-": 4,
  "*": 5,
  "/": 5,
  "%": 9,
};
/** `if` and `switch` need brackets inside anything else. */
const OPEN = 0.5;
const PREFIX = 6;
const CALL = 9;

/** A name after a dot, or a field or case where it is declared. */
const part = (name: string) => (KEYWORDS.has(name) ? `@"${name}"` : name);
/** A name that stands alone. */
const safe = (name: string) => (PRIMITIVES.has(name) || /^([iu]\d+|f(16|32|64|80|128))$/.test(name) ? `@"${name}"` : part(name));

export function zigType(type: Type, stored = false): string {
  switch (type.k) {
    case "num":
      return type.n === 1 ? "f32" : stored ? `[${type.n}]f32` : `kit.V${type.n}`;
    case "bool":
      return "bool";
    case "enum":
      return `g.${part(type.name)}`;
    case "struct":
      return type.name === "Moved" || type.name === "BlockHit"
        ? `kit.${type.name}`
        : type.name === "input"
          ? "kit.Input"
          : `g.${part(type.name)}`;
    case "id":
      return `kit.Id(g.${part(type.of)})`;
    // Extern structs cannot hold optionals. An id has its own way to say "none".
    case "optional":
      return stored ? zigType(type.of, true) : `?${zigType(type.of)}`;
    case "nothing":
      return "void";
    default:
      throw new Error(`no Zig type for ${type.k}`);
  }
}

/** How a value looks to Zig when nothing around it says which type is expected. */
type Look =
  /** It has its own type. */
  | "typed"
  /** It takes the type of what it is combined with, like 5. */
  | "literal"
  /** It only works where the type is known, like null. */
  | "needs"
  /** A vector inside a struct, which is an array there. */
  | "array";
/** What the surroundings of a value offer. `place` is like `known`, for a value that overwrites something it may read. */
type Spot = "known" | "place" | "alone";

type FieldsOf = (name: string) => ReadonlyMap<string, Type>;

class FnWriter {
  private readonly lines: string[] = [];
  private readonly names: Set<string>[] = [];
  private depth: number;
  private usesSelf = false;
  private usesContext = false;

  constructor(
    private readonly fn: FnItem | undefined,
    private readonly helpers: Set<string>,
    private readonly fieldsOf: FieldsOf,
    private readonly controls: ControlsItem | undefined,
  ) {
    this.depth = fn?.owner ? 2 : 1;
  }

  // ---- names ----

  private get indent(): string {
    return "    ".repeat(this.depth);
  }
  private self(): string {
    this.usesSelf = true;
    return "self";
  }
  private context(): string {
    this.usesContext = true;
    return "c";
  }
  private fresh(name: string): string {
    let out = safe(name);
    while (TAKEN.includes(out) || this.names.some(scope => scope.has(out))) name = out = `${name}_`;
    this.names.at(-1)?.add(out);
    return out;
  }
  private captured(local: Local | undefined): string {
    if (!local || local.reads === 0) return "_";
    return (local.zig = this.fresh(local.name));
  }

  // ---- values ----

  private look(e: Expr): Look {
    switch (e.k) {
      case "number":
        return "literal";
      case "none":
        return "needs";
      case "name":
        if (e.meaning?.k === "case") return "literal";
        if (e.meaning?.k === "field") return this.isVector(e) ? "array" : "typed";
        return e.name === "slot" && e.meaning?.k === "builtin" ? "needs" : "typed";
      case "dot":
        return this.isVector(e) ? "array" : "typed";
      case "unary":
        return e.op === "-" && this.look(e.of) === "literal" ? "literal" : "typed";
      case "if":
        return this.branches([e.then, e.else], e);
      case "match":
        return this.branches(
          e.arms.map(arm => arm.value),
          e,
        );
      default:
        return "typed";
    }
  }
  private branches(values: Expr[], whole: Expr): Look {
    return whole.type?.k !== "optional" && values.every(value => this.look(value) === "typed") ? "typed" : "needs";
  }
  private isVector(e: Expr): boolean {
    return e.type?.k === "num" && e.type.n > 1;
  }
  private typeOf(e: Expr): Type {
    if (!e.type) throw new Error(`no type for ${e.k} at ${e.pos}`);
    return e.type;
  }

  /** `above` is how strongly the surroundings bind. Brackets are added only where they are needed. */
  value(e: Expr, spot: Spot, above = 0): string {
    const look = this.look(e);
    if (spot === "alone" && look !== "typed") {
      if (e.k === "name" && e.meaning?.k === "case") return `${zigType(this.typeOf(e))}.${part(e.name)}`;
      return `@as(${zigType(this.typeOf(e))}, ${this.value(e, "known")})`;
    }
    const [text, strength] = this.bare(e, spot);
    return strength <= above ? `(${text})` : text;
  }
  private bare(e: Expr, spot: Spot): [string, number] {
    switch (e.k) {
      case "number":
        return [number(e.text), CALL];
      case "bool":
        return [String(e.value), CALL];
      case "none":
        return ["null", CALL];
      case "name":
        return [this.name(e), CALL];
      case "vector": {
        const parts = e.parts.map(part => this.value(part, "known")).join(", ");
        return [`${spot === "known" ? "." : zigType(this.typeOf(e))}{ ${parts} }`, CALL];
      }
      case "dot":
        return [this.dot(e), CALL];
      case "call":
        return [this.call(e), CALL];
      case "read":
        return [`${this.context()}.read(g.${part(e.entity)}, ${this.value(e.id, "known")})`, CALL];
      case "new":
        return [`${zigType(this.typeOf(e))}${this.inits(e.fields, spot, this.fieldsOf(e.name))}`, CALL];
      case "unary": {
        if (e.op === "!") return [`!${this.value(e.of, "alone", PREFIX - 1)}`, PREFIX];
        if (e.of.k === "number" && Number(e.of.text) === 0) return ["0", CALL];
        return [`-${this.value(e.of, this.look(e.of) === "literal" ? "known" : "alone", PREFIX)}`, PREFIX];
      }
      case "binary":
        return this.binary(e);
      case "if": {
        this.names.push(new Set());
        const [test, capture] = this.condition(e.condition);
        const then = this.into(e.then, this.typeOf(e), spot);
        this.names.pop();
        return [`if (${test})${capture} ${then} else ${this.into(e.else, this.typeOf(e), spot)}`, OPEN];
      }
      case "match": {
        const of = this.value(e.of, "alone");
        this.depth++;
        const arms = e.arms.map(arm => `${this.indent}.${part(arm.name)} => ${this.into(arm.value, this.typeOf(e), spot)},\n`).join("");
        this.depth--;
        return [`switch (${of}) {\n${arms}${this.indent}}`, OPEN];
      }
    }
  }
  /** A value for a place of type `want`, which may be optional when the value is not. */
  private into(e: Expr, want: Type, spot: Spot): string {
    const wraps = want.k === "optional" && this.typeOf(e).k !== "optional";
    return this.value(e, wraps ? "alone" : spot);
  }
  /** Like into, for a field, where optional ids are stored as plain ids. */
  private intoField(e: Expr, want: Type, spot: Spot): string {
    if (want.k !== "optional") return this.value(e, spot);
    if (e.k === "none") return ".{}";
    return this.typeOf(e).k === "optional" ? `${this.value(e, "alone")} orelse .{}` : this.value(e, "alone");
  }
  private name(e: Expr & { k: "name" }): string {
    const meaning = e.meaning;
    switch (meaning?.k) {
      case "field":
        return this.unstore(e, `${this.self()}.${part(e.name)}`);
      case "local":
        return meaning.local.zig;
      case "const":
        return `g.${part(e.name)}`;
      case "case":
        return `.${part(e.name)}`;
      default: {
        const c = this.context();
        if (e.name === "slot") return `@floatFromInt(${c}.slot)`;
        return e.name === "id" ? `${c}.id(${zigType(this.typeOf(e)).slice("kit.Id(".length)}` : `${c}.${e.name}`;
      }
    }
  }
  private unstore(e: Expr, stored: string): string {
    if (e.type?.k !== "optional") return stored;
    this.helpers.add("maybe");
    return `g.maybe(${stored})`;
  }
  private dot(e: Expr & { k: "dot" }): string {
    const of = this.typeOf(e.of);
    if (of.k === "num")
      return `${this.look(e.of) === "array" ? this.bare(e.of, "alone")[0] : this.value(e.of, "alone", CALL - 1)}[${"xyz".indexOf(e.name)}]`;
    const start = this.value(e.of, "alone", CALL - 1);
    if (of.k === "struct" && of.name === "input" && this.controls?.buttons.some(b => b.name === e.name))
      return `${start}.held(@backingInt(g.${safe(this.controls.name)}.${part(e.name)}))`;
    if (of.k === "entity" && of.loop) return e.name === "id" ? `${start}.id` : this.unstore(e, `${start}.it.${part(e.name)}`);
    return this.unstore(e, `${start}.${part(e.name)}`);
  }
  private inits(fields: Init[], spot: Spot, types: ReadonlyMap<string, Type>): string {
    if (fields.length === 0) return "{}";
    const inner = spot === "known" ? "known" : "place";
    const values = fields.map(f => `.${part(f.name)} = ${this.intoField(f.value, types.get(f.name) ?? this.typeOf(f.value), inner)}`);
    return `{ ${values.join(", ")} }`;
  }
  private binary(e: Expr & { k: "binary" }): [string, number] {
    const { op, left, right } = e;
    const strength = STRENGTH[op] ?? 0;
    const [a, b] = [this.look(left), this.look(right)];
    if ((op === "==" || op === "!=") && this.typeOf(left).k === "id") {
      const text = `${this.value(left, "alone", CALL - 1)}.eql(${this.value(right, "known")})`;
      return op === "==" ? [text, CALL] : [`!${text}`, PREFIX];
    }
    const vector = this.isVector(left) ? left : this.isVector(right) ? right : undefined;
    const side = (of: Expr, other: Look, above: number): string => {
      if (vector && !this.isVector(of)) return `@as(${zigType(this.typeOf(vector))}, @splat(${this.value(of, "known")}))`;
      return this.value(of, this.look(of) === "literal" && other !== "literal" ? "known" : "alone", above);
    };
    if (op === "%") {
      const divisor = side(right, a, 0);
      // Zig leaves a divisor below zero undefined.
      return [`@mod(${side(left, b, 0)}, ${right.k === "number" ? divisor : `@abs(${divisor})`})`, CALL];
    }
    const zig = op === "&&" ? "and" : op === "||" ? "or" : op;
    // With literals on both sides, giving the left one a type is enough.
    const first = side(left, b, strength === 3 ? 3 : strength - 1);
    return [`${first} ${zig} ${side(right, b === "literal" && a === "literal" ? "typed" : a, strength)}`, strength];
  }
  private call(e: Expr & { k: "call" }): string {
    const known = () => e.args.map(arg => this.value(arg, "known"));
    const alone = () => e.args.map(arg => this.value(arg, "alone"));
    if (e.target) {
      const params = e.target.params;
      const args = e.args.map((arg, i) => this.into(arg, params[i]!.local!.type, "known"));
      const name = part(e.name);
      return e.target.owner ? `${this.self()}.${name}(${[this.context(), ...args].join(", ")})` : `g.${name}(${args.join(", ")})`;
    }
    switch (e.name) {
      case "abs":
      case "floor":
      case "sqrt":
      case "sin":
      case "cos":
        return `@${e.name}(${alone().join(", ")})`;
      case "min":
      case "max": {
        const typed = Math.max(
          0,
          e.args.findIndex(arg => this.look(arg) !== "literal"),
        );
        return `@${e.name}(${e.args.map((arg, i) => this.value(arg, i !== typed && this.look(arg) === "literal" ? "known" : "alone")).join(", ")})`;
      }
      case "approach":
      case "dot":
      case "length":
      case "normalize":
        return `kit.${e.name}(${alone().join(", ")})`;
      case "slide":
        return `kit.slide(${known().join(", ")})`;
      case "ray_level":
        return `kit.rayLevel(${known().join(", ")})`;
      case "ray_box":
        return `kit.rayBox(${known().join(", ")})`;
      case "place":
        return `${this.context()}.place(${known().join(", ")})`;
      case "layer":
        return `kit.layer(${known().slice(0, 2).join(", ")}, ${this.kind(e.args[2]!)})`;
      case "block_at":
        return `kit.blockAt(${zigType(this.typeOf(e))}, ${known().join(", ")})`;
      case "put_block":
        return `${this.context()}.putBlock(${known()[0]}, ${this.kind(e.args[1]!)})`;
      case "ray_block":
        return `kit.rayBlock(${known().join(", ")})`;
      case "clock":
        return `${this.context()}.clock()`;
      case "draw_sky":
        return `${this.context()}.sky(${known().join(", ")})`;
      case "draw_ground":
        return `${this.context()}.ground(${known().join(", ")})`;
      case "draw_panel":
        return `${this.context()}.panel(${known().join(", ")})`;
      case "camera":
        return `${this.context()}.camera(${known().join(", ")})`;
      case "characters":
        return `${this.context()}.characters()`;
      case "draw_character":
        return `${this.context()}.character(${known().join(", ")})`;
      case "character_holds":
        return `${this.context()}.characterHolds(${known().join(", ")})`;
      case "draw_box_aimed":
        return `${this.context()}.boxAimed(${known().join(", ")})`;
      case "draw_box":
        return `${this.context()}.box(${known().join(", ")})`;
      default:
        return `kit.${e.name}(${known().join(", ")})`;
    }
  }
  /** A kind of block with its type, because the engine takes the kinds of any game. */
  private kind(e: Expr): string {
    const text = this.value(e, "known");
    const type = zigType(this.typeOf(e));
    return text.startsWith(".") ? type + text : e.k === "name" ? text : `@as(${type}, ${text})`;
  }
  private condition(condition: (Expr & { k: "if" })["condition"]): [string, string] {
    const test = this.value(condition.value, "alone");
    return [test, condition.k === "let" ? ` |${this.captured(condition.local)}|` : ""];
  }

  // ---- statements ----

  private put(text: string): void {
    this.lines.push(`${this.indent}${text}\n`);
  }
  private block(body: Statement[], first: () => void = () => {}): void {
    this.depth++;
    this.names.push(new Set());
    first();
    body.forEach((s, i) => {
      // Keep the empty lines of the source.
      if (i > 0 && /\n\s*\n(\s*\/\/[^\n]*\n)*\s*$/.test(this.fn!.source.text.slice(0, s.pos).slice(-400))) this.lines.push("\n");
      this.statement(s);
    });
    this.names.pop();
    this.depth--;
  }
  private ifStatement(s: Statement & { k: "if" }, before: string): void {
    this.names.push(new Set());
    const [test, capture] = this.condition(s.condition);
    const start = `${before}if (${test})${capture} {`;
    if (before) this.lines.push(`${this.indent}${start}\n`);
    else this.put(start);
    this.block(s.then);
    this.names.pop();
    const only = s.else?.length === 1 ? s.else[0] : undefined;
    if (only?.k === "if") return this.ifStatement(only, "} else ");
    if (s.else?.length) {
      this.put("} else {");
      this.block(s.else);
    }
    this.put("}");
  }
  /** The place a value is stored in, such as `self.position[1]`. */
  private target(e: Expr): string {
    if (e.k === "name") return e.meaning?.k === "local" ? e.meaning.local.zig : `${this.self()}.${part(e.name)}`;
    if (e.k !== "dot") throw new Error("not a place");
    return this.typeOf(e.of).k === "num" ? `${this.target(e.of)}[${"xyz".indexOf(e.name)}]` : `${this.target(e.of)}.${part(e.name)}`;
  }
  private assign(s: Statement & { k: "assign" }): void {
    const to = this.target(s.target);
    const type = this.typeOf(s.target);
    const stored = !(s.target.k === "name" && s.target.meaning?.k === "local");
    if (s.op === "=") return this.put(`${to} = ${stored ? this.intoField(s.value, type, "place") : this.into(s.value, type, "place")};`);
    const scalar = type.k === "num" && type.n === 1;
    const vector = zigType(type);
    const by = scalar
      ? this.value(s.value, this.look(s.value) === "literal" ? "known" : "alone")
      : this.isVector(s.value)
        ? this.value(s.value, "alone", stored ? 4 : 0)
        : `@as(${vector}, @splat(${this.value(s.value, "known")}))`;
    if (scalar || !stored) return this.put(`${to} ${s.op} ${by};`);
    this.put(`${to} = @as(${vector}, ${to}) ${s.op[0]} ${by};`);
  }
  private statement(s: Statement): void {
    switch (s.k) {
      case "let": {
        const local = s.local!;
        const typed = this.look(s.value) === "typed" && local.type.k !== "optional";
        // Read the value first, since it cannot see the new name.
        const value = this.into(s.value, local.type, typed ? "alone" : "known");
        const optional = local.type.k === "optional" && local.type.of.k !== "entity";
        local.zig = this.fresh(local.name);
        this.put(
          `${local.changed ? "var" : "const"} ${local.zig}${typed || (local.type.k === "optional" && !optional) ? "" : `: ${zigType(local.type)}`} = ${value};`,
        );
        return;
      }
      case "assign":
        return this.assign(s);
      case "call": {
        const text = this.value(s.call, "alone");
        return this.put(`${s.call.type?.k === "nothing" ? "" : "_ = "}${text};`);
      }
      case "if":
        return this.ifStatement(s, "");
      case "each": {
        const list = this.fresh(`${s.name}_list`);
        this.put(`var ${list} = ${this.context()}.all(g.${part(s.entity)});`);
        this.names.push(new Set());
        this.put(`while (${list}.next()) |${this.captured(s.local)}| {`);
        this.block(s.body);
        this.names.pop();
        return this.put("}");
      }
      case "count":
        return this.count(s);
      case "return":
        return this.put(s.value ? `return ${this.into(s.value, this.fn!.resultType, "known")};` : "return;");
      case "break":
      case "continue":
        return this.put(`${s.k};`);
      case "remove":
        return this.put(`${this.context()}.remove();`);
      case "send":
        return this.put(`${this.context()}.send(g.${part(s.entity!)}, ${this.value(s.target, "known")}, ${this.value(s.event, "alone")});`);
      case "spawn": {
        if (s.value.k !== "new") return;
        return this.put(
          `${this.context()}.spawn(g.${part(s.value.name)}${this.inits(s.value.fields, "known", this.fieldsOf(s.value.name))});`,
        );
      }
    }
  }
  private count(s: Statement & { k: "count" }): void {
    const whole = (e: Expr) => e.k === "number";
    const used = (s.local?.reads ?? 0) > 0;
    let start = "";
    let range: string;
    if (whole(s.from) && whole(s.to)) range = `${this.value(s.from, "known")}..${this.value(s.to, "known")}`;
    else {
      this.helpers.add("rounds");
      start = this.value(s.from, "known");
      if (!whole(s.from)) {
        const name = this.fresh(`${s.name}_start`);
        this.put(`const ${name}: f32 = ${start};`);
        start = name;
      }
      range = `0..g.rounds(${start}, ${this.value(s.to, "known")})`;
    }
    this.names.push(new Set());
    const index = used ? this.fresh(`${s.name}_index`) : "_";
    this.put(`for (${range}) |${index}| {`);
    this.block(s.body, () => {
      if (!used) return;
      const local = s.local!;
      local.zig = this.fresh(local.name);
      const plain = start === "" || start === "0";
      this.put(`const ${local.zig}${plain ? ": f32 = " : ` = ${start} + @as(f32, `}@floatFromInt(${index})${plain ? "" : ")"};`);
    });
    this.names.pop();
    this.put("}");
  }

  // ---- the whole function ----

  write(fn: FnItem): string {
    const params = new Set<string>();
    this.names.push(params);
    const given = fn.params.map(p => {
      const name = this.captured(p.local);
      return `${name}: ${zigType(p.local!.type)}`;
    });
    if (fn.handles && given.length === 0) given.push(`_: g.${part(fn.handles)}`);
    this.depth--;
    this.block(fn.body);
    const outer = this.indent;
    if (fn.owner) {
      const changes = fn.handles || fn.name === "update" || fn.name === "join" || fn.changes;
      given.unshift(
        `${this.usesSelf ? "self" : "_"}: ${changes ? "*" : "*const "}${safe(fn.owner.name)}`,
        `${this.usesContext ? "c" : "_"}: *g.Context`,
      );
    }
    const body = this.lines.length ? `{\n${this.lines.join("")}${outer}}` : "{}";
    return `${outer}pub fn ${safe(fn.name)}(${given.join(", ")}) ${zigType(fn.resultType)} ${body}\n`;
  }
  /** A start value or a const. */
  start(e: Expr, type: Type, stored: boolean): string {
    this.depth = stored ? 1 : 0;
    return stored ? this.intoField(e, type, "known") : this.into(e, type, "known");
  }
}

function number(text: string): string {
  const plain = text.replace(/^0+(?=\d)/, "");
  // Zig refuses whole numbers that an f32 cannot hold exactly, but rounds the others.
  return !plain.includes(".") && Number(plain) > 2 ** 24 ? `${plain}.0` : plain;
}
/** A number worked out by the compiler, without the noise of floating point. */
const rounded = (x: number) => String(Object.is(x, -0) ? 0 : Number(x.toPrecision(7)));
const vector = (v: number[]) => `.{ ${v.map(rounded).join(", ")} }`;
const text = (names: string[]) => (names.length > 1 ? `{ "${names.join('", "')}" }` : `{${names.map(name => `"${name}"`).join("")}}`);

export function write(items: Item[]): Map<string, string> {
  const helpers = new Set<string>();
  const structs = new Map(items.flatMap(item => (item.k === "struct" || item.k === "event" ? [[item.name, item] as const] : [])));
  const enums = new Map(items.flatMap(item => (item.k === "enum" ? [[item.name, item] as const] : [])));

  const fieldsOf: FieldsOf = name => {
    const item = items.find(i => i.name === name);
    const fields = item && "fields" in item ? item.fields : [];
    return new Map(fields.flatMap(f => (f.type ? [[f.name, f.type] as const] : [])));
  };
  const controls = items.find(item => item.k === "controls");
  const writerOf = (fn: FnItem | undefined) => new FnWriter(fn, helpers, fieldsOf, controls);

  /** What a field holds when no start value is given. */
  function empty(type: Type): string {
    switch (type.k) {
      case "num":
        return type.n === 1 ? "0" : "@splat(0)";
      case "bool":
        return "false";
      case "enum":
        return `.${part(enums.get(type.name)!.cases[0]!)}`;
      case "struct": {
        const fields = structs.get(type.name)?.fields ?? [];
        return fields.length ? `.{ ${fields.map(f => `.${part(f.name)} = ${empty(f.type!)}`).join(", ")} }` : ".{}";
      }
      default:
        return ".{}";
    }
  }
  const field = (f: FieldNode, start: string) => `${part(f.name)}: ${zigType(f.type!, true)}${start}`;
  function struct(item: StructItem): string {
    const fields = item.fields.map(f => field(f, ""));
    const line = `pub const ${safe(item.name)} = extern struct {${fields.length ? ` ${fields.join(", ")} ` : ""}};\n`;
    return line.length <= 120 ? line : `pub const ${safe(item.name)} = extern struct {\n${fields.map(f => `    ${f},\n`).join("")}};\n`;
  }
  function constant(item: ConstItem): string {
    return `pub const ${safe(item.name)}: ${zigType(item.type!)} = ${writerOf(undefined).start(item.value, item.type!, false)};\n`;
  }
  function entity(item: EntityItem): string {
    const fields = item.fields.map(f => {
      const start = f.value ? writerOf(undefined).start(f.value, f.type!, true) : empty(f.type!);
      return `    ${field(f, ` = ${start}`)},\n`;
    });
    const local = item.fields.filter(f => f.local).map(f => f.name);
    const angles = item.fields.filter(f => f.type?.k === "num" && f.type.n === 1 && zigUnitIsAngle(f.type)).map(f => f.name);
    return [
      `pub const ${safe(item.name)} = extern struct {\n${fields.join("")}${fields.length ? "\n" : ""}`,
      `    pub const capacity = ${item.capacity};\n`,
      item.controlled ? "    pub const controlled = true;\n" : "",
      `    pub const local_fields = [_][]const u8${text(local)};\n`,
      `    pub const angle_fields = [_][]const u8${text(angles)};\n`,
      ...item.fns.map(f => `\n${writerOf(f).write(f)}`),
      "};\n",
    ].join("");
  }
  function scene(item: SceneItem): string {
    const list = (rows: string[]) => (rows.length ? `&.{\n${rows.map(row => `        ${row},\n`).join("")}    }` : "&.{}");
    const blocks = item.blocks.map(b => `.{ .center = ${vector(b.center)}, .size = ${vector(b.size)}, .color = ${vector(b.color)} }`);
    return `pub const ${safe(item.name)} = struct {\n    pub const places: []const [3]f32 = ${list(item.places.map(vector))};\n    pub const blocks: []const kit.Block = ${list(blocks)};\n};\n`;
  }
  function world(name: string, of: World): string {
    const kinds = of.kinds.map(
      k => `        .{ .color = ${vector(k.value!.color)}, .glow = ${rounded(k.value!.glow)}, .surface = .${k.surface} },\n`,
    );
    const column = writerOf(of.column).write({ ...of.column, name: "column" });
    return `pub const ${part(`${name}_blocks`)} = struct {\n    pub const size: [3]u32 = ${vector(of.cells)};\n    pub const kinds = [_]kit.Kind{\n${kinds.join("")}    };\n\n${column.replace(/^(?=.)/gm, "    ")}};\n`;
  }
  function one(item: Item): string {
    switch (item.k) {
      case "const":
        return constant(item);
      case "enum":
        return `pub const ${safe(item.name)} = enum(u8) { ${item.cases.map(part).join(", ")} };\n${item.blocks ? world(item.name, item.blocks) : ""}`;
      case "struct":
      case "event":
        return struct(item);
      case "fn":
        return writerOf(item).write(item);
      case "entity":
        return entity(item);
      case "scene":
        return scene(item);
      case "controls":
        return `pub const ${safe(item.name)} = enum(u5) { ${item.buttons.map(b => part(b.name)).join(", ")} };\n`;
    }
  }

  const out = new Map<string, string>();
  for (const [source, own] of Map.groupBy(items, item => item.source)) {
    const parts = own.map((item, i) => {
      const together = item.k === "const" && own[i - 1]?.k === "const";
      return `${together ? "" : "\n"}${one(item)}`;
    });
    out.set(zigFile(source.name), `${HEADER(source.name)}const kit = @import("kit");\nconst g = @import("game.zig");\n${parts.join("")}`);
  }

  const from = (item: Item) => `@import("${zigFile(item.source.name)}").${part(item.name)}`;
  const tuple = (kind: Item["k"]) => {
    const names = items.filter(item => item.k === kind).map(item => safe(item.name));
    return names.length > 1 ? `.{ ${names.join(", ")} }` : `.{${names.join("")}}`;
  };
  const room = items.find(item => item.k === "scene");
  const land = items.find(item => item.k === "enum" && item.blocks);
  out.set(
    "game.zig",
    [
      HEADER("all .game files"),
      'const kit = @import("kit");\nconst play = @import("play");\n\n',
      ...items.map(item => `pub const ${safe(item.name)} = ${from(item)};\n`),
      `\npub const entities = ${tuple("entity")};\npub const events = ${tuple("event")};\n`,
      `pub const level: []const kit.Block = ${room ? `${from(room)}.blocks` : "&.{}"};\n`,
      `pub const places: []const [3]f32 = ${room ? `${from(room)}.places` : "&.{}"};\n`,
      `pub const buttons = [_]kit.Button{${controls ? `\n${controls.buttons.map(button).join("")}` : ""}};\n`,
      land ? `pub const blocks = @import("${zigFile(land.source.name)}").${part(`${land.name}_blocks`)};\n` : "",
      "pub const Context = play.Context(@This());\n",
      helpers.has("maybe") ? MAYBE : "",
      helpers.has("rounds") ? ROUNDS : "",
    ].join(""),
  );
  return out;
}

function button({ keys }: Button): string {
  const all = Array.from({ length: MAX_KEYS }, (_, i) => `.${part(keys[i] ?? "none")}`);
  return `    .{ .keys = .{ ${all.join(", ")} } },\n`;
}
const zigUnitIsAngle = (type: Type & { k: "num" }) => type.unit["rad"] === 1 && Object.keys(type.unit).length === 1;
export const zigFile = (name: string) => name.replace(/\.game$/, ".zig");

const MAYBE = `
/// Fields store an optional id as a plain one.
pub fn maybe(id: anytype) ?@TypeOf(id) {
    return if (id.slot == @TypeOf(id).none) null else id;
}
`;
const ROUNDS = `
/// How often \`for i in from..to\` goes round. The limit keeps a wrong number from hanging the game.
pub fn rounds(from: f32, to: f32) usize {
    return @intFromFloat(@min(@max(@ceil(to - from), 0), 1_000_000));
}
`;
