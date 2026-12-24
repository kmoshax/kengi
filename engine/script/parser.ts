// Turns tokens into a syntax tree. A mistake ends the current top-level item, and parsing goes on at the next.
import type {
  BlockKind,
  Button,
  Condition,
  Expr,
  FieldNode,
  FnItem,
  Init,
  Item,
  Param,
  SceneStep,
  Source,
  Statement,
  TypeNode,
} from "./ast.ts";
import { num } from "./ast.ts";
import type { Token, Unit } from "./lexer.ts";
import { KEYS, MAX_BUTTONS, MAX_KEYS, MAX_KINDS, MAX_PLAYERS, SURFACES } from "./limits.ts";
import { combine, lex, Mistake, showUnit, UNITS } from "./lexer.ts";

const TOP = ["const", "fn", "enum", "struct", "event", "entity", "controls", "blocks", "scene"];
const WORDS = new Set([
  ...TOP,
  "let",
  "var",
  "if",
  "else",
  "for",
  "in",
  "while",
  "break",
  "continue",
  "return",
  "match",
  "send",
  "spawn",
  "remove",
  "true",
  "false",
  "none",
]);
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
  "%": 5,
};
const CHANGES = ["=", "+=", "-=", "*=", "/="];
const DEFAULT_CAPACITY = 256;
const MAX_CAPACITY = 65535;

export type Parsed = { items: Item[]; mistakes: Mistake[]; /** Names of items that could not be read. */ broken: string[] };

export function parse(source: Source): Parsed {
  const tokens = lex(source.text);
  const last = tokens[tokens.length - 1]!;
  let at = 0;
  /** Inside `if`, `match` and `for` headers, `Name {` starts the body, not a value. */
  let inHeader = false;

  const raw = (ahead = 0): Token => tokens[at + ahead] ?? last;
  function peek(): Token {
    const token = raw();
    if (token.mistake) throw token.mistake;
    return token;
  }
  const quote = (token: Token) =>
    token.kind === "end" ? token.text : `\`${token.text}${token.unit ? showUnit(token.unit).replace(/^1\//, "/") : ""}\``;
  const matches = (token: Token, text: string) => token.text === text && (token.kind === "symbol" || token.kind === "name");
  const is = (text: string) => matches(peek(), text);
  const eat = (text: string) => (is(text) ? (at++, true) : false);
  const lineOf = (pos: number) => source.text.slice(0, pos).split("\n").length;

  function need(text: string, hint = ""): Token {
    const token = peek();
    if (is(text)) return (at++, token);
    throw new Mistake(token.pos, `expected \`${text}\` but found ${quote(token)}`, hint);
  }
  function name(what: string): Token {
    const token = peek();
    if (token.kind !== "name") throw new Mistake(token.pos, `expected ${what} but found ${quote(token)}`);
    if (WORDS.has(token.text)) throw new Mistake(token.pos, `\`${token.text}\` is a word of the language and cannot be a name`);
    if (token.text === "_") throw new Mistake(token.pos, "`_` cannot be a name", "use any name, even if nothing reads it");
    at++;
    return token;
  }
  /** Reads until the closing bracket. */
  function body(read: () => void): number {
    const open = need("{");
    for (;;) {
      const token = peek();
      if (eat("}")) return token.pos;
      if (token.kind === "end" || (token.fresh && TOP.includes(token.text) && matches(raw(), token.text) && startsLine(token))) {
        throw new Mistake(token.pos, "a `}` is missing before this", `the \`{\` on line ${lineOf(open.pos)} is still open`);
      }
      read();
    }
  }
  /** Reads items that are separated by a comma, a new line, or both. */
  function list(read: () => void): void {
    body(() => {
      read();
      if (!eat(",") && !is("}") && !peek().fresh) throw new Mistake(peek().pos, `expected \`,\` or \`}\` but found ${quote(peek())}`);
    });
  }
  const startsLine = (token: Token) => token.pos === 0 || source.text[token.pos - 1] === "\n";

  // ---- types ----

  function unit(): Unit {
    const one = (): Unit => {
      const token = peek();
      const found = UNITS.get(token.text);
      if (token.kind !== "name" || !found)
        throw new Mistake(token.pos, `expected a unit but found ${quote(token)}`, `units are ${[...UNITS.keys()].join(", ")}`);
      at++;
      return found;
    };
    const first = peek();
    let out: Unit;
    if (first.kind === "number" && first.text === "1" && first.unit) ((out = first.unit), at++);
    else out = one();
    while (is("/") || is("*")) {
      const sign = eat("/") ? -1 : (at++, 1);
      out = combine(out, one(), sign);
    }
    return out;
  }
  function type(): TypeNode {
    const token = peek();
    const node = bareType(token);
    if (eat("?")) node.optional = true;
    return node;
  }
  function closeAngle(): void {
    // `vec3<m>=` is read as `>=`, so take that token apart.
    const token = peek();
    if (matches(token, ">=")) tokens.splice(at, 1, { ...token, text: ">" }, { ...token, text: "=", pos: token.pos + 1 });
    need(">");
  }
  function bareType(token: Token): TypeNode {
    const base = { pos: token.pos, optional: false };
    if (token.kind === "number" || UNITS.has(token.text)) return { ...base, type: num(1, unit()) };
    if (token.kind !== "name") throw new Mistake(token.pos, `expected a type but found ${quote(token)}`);
    at++;
    switch (token.text) {
      case "number":
        return { ...base, type: num() };
      case "bool":
        return { ...base, type: { k: "bool" } };
      case "vec2":
      case "vec3": {
        let of: Unit = {};
        if (eat("<")) {
          if (!eat("number")) of = unit();
          closeAngle();
        }
        return { ...base, type: num(token.text === "vec2" ? 2 : 3, of) };
      }
      case "id": {
        need("<", "an id says what it belongs to, like `id<Player>`");
        const of = name("the name of an entity");
        closeAngle();
        return { ...base, pos: of.pos, idOf: of.text };
      }
      default:
        return { ...base, name: token.text };
    }
  }

  // ---- expressions ----

  function within<T>(header: boolean, read: () => T): T {
    const before = inHeader;
    inHeader = header;
    try {
      return read();
    } finally {
      inHeader = before;
    }
  }
  const header = () => within(true, () => expression());
  const free = () => within(false, () => expression());

  function expression(above = 0): Expr {
    let left = unary();
    let compared = false;
    for (;;) {
      const op = peek();
      const strength = op.kind === "symbol" ? STRENGTH[op.text] : undefined;
      if (strength === undefined || strength <= above) return left;
      if (strength === 3 && compared) throw new Mistake(op.pos, "comparisons cannot be chained", "write `a < b && b < c`");
      compared = strength === 3;
      at++;
      left = { k: "binary", op: op.text, at: op.pos, pos: left.pos, left, right: expression(strength) };
    }
  }
  function unary(): Expr {
    const token = peek();
    if (eat("-")) return { k: "unary", op: "-", pos: token.pos, of: unary() };
    if (eat("!")) return { k: "unary", op: "!", pos: token.pos, of: unary() };
    return postfix();
  }
  function postfix(): Expr {
    let out = primary();
    while (eat(".")) {
      const part = peek();
      if (part.kind !== "name") throw new Mistake(part.pos, `expected a name after the dot but found ${quote(part)}`);
      at++;
      if (is("(") && !peek().fresh)
        throw new Mistake(part.pos, "nothing can be called with a dot", `functions are called by name: \`${part.text}(...)\``);
      out = { k: "dot", pos: out.pos, of: out, name: part.text, at: part.pos };
    }
    return out;
  }
  function primary(): Expr {
    const token = peek();
    const pos = token.pos;
    if (token.kind === "number") {
      at++;
      return { k: "number", pos, text: token.text, ...(token.unit ? { unit: token.unit } : {}) };
    }
    if (eat("(")) {
      const parts = within(false, () => {
        const all = [expression()];
        while (eat(",")) all.push(expression());
        return all;
      });
      need(")");
      if (parts.length > 3) throw new Mistake(pos, "a vector has 2 or 3 parts");
      return parts.length === 1 ? parts[0]! : { k: "vector", pos, parts };
    }
    if (eat("true")) return { k: "bool", pos, value: true };
    if (eat("false")) return { k: "bool", pos, value: false };
    if (eat("none")) return { k: "none", pos };
    if (eat("match")) return match(pos);
    if (eat("if")) return ifValue(pos);
    if (token.kind !== "name" || WORDS.has(token.text)) {
      const hint = matches(token, "spawn")
        ? "`spawn` stands alone and gives nothing back"
        : matches(token, ".")
          ? "write a digit before the point, like `0.5`"
          : "";
      throw new Mistake(pos, `expected a value but found ${quote(token)}`, hint);
    }
    at++;
    const next = peek();
    if (!next.fresh && eat("(")) {
      const args: Expr[] = [];
      while (!is(")")) {
        args.push(free());
        if (!eat(",")) break;
      }
      need(")");
      return { k: "call", pos, name: token.text, args };
    }
    if (!next.fresh && eat("[")) {
      const id = free();
      need("]");
      return { k: "read", pos, entity: token.text, id };
    }
    if (!inHeader && !next.fresh && is("{")) return literal(token);
    return { k: "name", pos, name: token.text };
  }
  /** The part of `Damage { amount: 5 }` after the name. */
  function literal(of: Token): Expr {
    const fields: Init[] = [];
    within(false, () =>
      list(() => {
        const field = name("a field name");
        need(":");
        fields.push({ name: field.text, pos: field.pos, value: expression() });
      }),
    );
    return { k: "new", pos: of.pos, name: of.text, fields };
  }
  function match(pos: number): Expr {
    const of = header();
    const arms: Init[] = [];
    within(false, () =>
      list(() => {
        const arm = peek();
        if (arm.kind !== "name") throw new Mistake(arm.pos, `expected a case but found ${quote(arm)}`);
        at++;
        need("=>");
        arms.push({ name: arm.text, pos: arm.pos, value: expression() });
      }),
    );
    return { k: "match", pos, of, arms };
  }
  function condition(): Condition {
    if (!eat("let")) return { k: "test", value: header() };
    const bound = name("a name");
    need("=");
    return { k: "let", name: bound.text, pos: bound.pos, value: header() };
  }
  function ifValue(pos: number): Expr {
    const test = condition();
    const branch = () => {
      need("{");
      const value = free();
      need("}", "here `if` gives a value, so each side is one value");
      return value;
    };
    const then = branch();
    need("else", "an `if` that gives a value needs an `else`");
    const start = peek().pos;
    return { k: "if", pos, condition: test, then, else: eat("if") ? ifValue(start) : branch() };
  }

  // ---- statements ----

  function block(): { body: Statement[]; end: number } {
    const out: Statement[] = [];
    const end = within(false, () => body(() => out.push(statement())));
    return { body: out, end };
  }
  function ifStatement(pos: number): Statement {
    const test = condition();
    const then = block().body;
    if (!eat("else")) return { k: "if", pos, condition: test, then };
    const start = peek().pos;
    return { k: "if", pos, condition: test, then, else: eat("if") ? [ifStatement(start)] : block().body };
  }
  function range(): { from: Expr; to: Expr } {
    const from = header();
    need("..", "count with `for i in 0..10`, or visit entities with `for p in Player`");
    return { from, to: header() };
  }
  function forStatement(pos: number): Statement {
    const variable = name("a name");
    need("in");
    const base = { pos, name: variable.text, at: variable.pos };
    const entity = peek();
    if (entity.kind === "name" && matches(raw(1), "{")) {
      at++;
      return { k: "each", ...base, entity: entity.text, entityAt: entity.pos, body: block().body };
    }
    return { k: "count", ...base, ...range(), body: block().body };
  }
  function statement(): Statement {
    const token = peek();
    const pos = token.pos;
    switch (token.kind === "name" ? token.text : "") {
      case "let":
      case "var": {
        at++;
        const variable = name("a name");
        const declared = eat(":") ? type() : undefined;
        need("=", `\`${token.text}\` needs a value`);
        return {
          k: "let",
          pos,
          name: variable.text,
          at: variable.pos,
          mutable: token.text === "var",
          ...(declared ? { declared } : {}),
          value: expression(),
        };
      }
      case "if":
        return (at++, ifStatement(pos));
      case "for":
        return (at++, forStatement(pos));
      case "return": {
        at++;
        return is("}") || peek().fresh ? { k: "return", pos } : { k: "return", pos, value: expression() };
      }
      case "break":
        return (at++, { k: "break", pos });
      case "continue":
        return (at++, { k: "continue", pos });
      case "remove": {
        at++;
        if (is("(")) throw new Mistake(peek().pos, "expected the end of the line but found `(`", "write only `remove`");
        return { k: "remove", pos };
      }
      case "send": {
        at++;
        const event = literal(name("the name of an event"));
        need("to", "say who gets it: `send Event { } to some_id`");
        return { k: "send", pos, event, target: expression() };
      }
      case "spawn":
        return (at++, { k: "spawn", pos, value: literal(name("the name of an entity")) });
      case "while":
        throw new Mistake(pos, "there is no `while`", "use `for i in 0..10 { }`, with `break` to stop early");
      case "match":
        throw new Mistake(pos, "`match` gives a value and cannot stand alone", "write `let x = match ...`, or use `if`");
      case "else":
        throw new Mistake(pos, "this `else` has no `if`");
    }
    if (token.kind !== "name") throw new Mistake(pos, `expected a statement but found ${quote(token)}`);
    const target = postfix();
    const op = peek();
    if (op.kind === "symbol" && CHANGES.includes(op.text)) {
      at++;
      return { k: "assign", pos, op: op.text, at: op.pos, target, value: expression() };
    }
    if (target.k === "call") {
      if (is("{") || is(":")) throw new Mistake(pos, "a function cannot start inside another function", "a `}` is missing above");
      return { k: "call", pos, call: target };
    }
    if (target.k === "new")
      throw new Mistake(pos, "this value is not used", `write \`send ${target.name} { } to some_id\` or \`spawn ${target.name} { }\``);
    if (is("+") || is("-")) throw new Mistake(op.pos, `expected a change but found ${quote(op)}`, "write `x += 1`");
    if (op.fresh || is("}"))
      throw new Mistake(pos, "this does nothing", target.k === "name" ? `change it with \`=\`, or call it with \`${target.name}()\`` : "");
    throw new Mistake(op.pos, `expected a change like \`=\` or \`+=\` but found ${quote(op)}`);
  }

  // ---- top level ----

  function params(): Param[] {
    const out: Param[] = [];
    need("(");
    while (!is(")")) {
      const param = name("a parameter name");
      need(":", "a parameter needs a type, like `dt: s`");
      out.push({ name: param.text, pos: param.pos, declared: type() });
      if (!eat(",")) break;
    }
    need(")");
    return out;
  }
  function fn(at: Token, rest: { params: Param[]; handles?: string }): FnItem {
    const result = eat(":") ? type() : undefined;
    if (is("-")) throw new Mistake(peek().pos, "expected `{` but found `-`", "write the result type after a colon: `name(): m { }`");
    const { body, end } = block();
    return {
      k: "fn",
      name: at.text,
      pos: at.pos,
      source,
      ...rest,
      ...(result ? { result } : {}),
      body,
      end,
      resultType: { k: "nothing" },
      calls: [],
      changes: false,
      draws: false,
    };
  }
  function fields(what: string): FieldNode[] {
    const out: FieldNode[] = [];
    list(() => {
      const field = name("a field name");
      need(":");
      out.push({ name: field.text, pos: field.pos, declared: type(), local: false });
      if (is("=")) throw new Mistake(peek().pos, `a field of ${what} has no start value`, "give the value where it is made");
    });
    return out;
  }
  function entity(at_: Token): Item {
    let capacity: number | undefined;
    if (eat("[")) {
      const count = peek();
      if (count.kind !== "number" || count.unit || !/^\d+$/.test(count.text))
        throw new Mistake(count.pos, `expected a whole number but found ${quote(count)}`);
      at++;
      capacity = Number(count.text);
      if (capacity < 1 || capacity > MAX_CAPACITY) throw new Mistake(count.pos, `the most that can exist is from 1 to ${MAX_CAPACITY}`);
      need("]");
      if (is("controlled") && capacity > MAX_PLAYERS) throw new Mistake(count.pos, `there are at most ${MAX_PLAYERS} players`);
    }
    const controlled = eat("controlled");
    const item: Item = {
      k: "entity",
      name: at_.text,
      pos: at_.pos,
      source,
      controlled,
      fields: [],
      fns: [],
      capacity: capacity ?? (controlled ? MAX_PLAYERS : DEFAULT_CAPACITY),
    };
    body(() => {
      if (matches(raw(), "fn")) throw new Mistake(peek().pos, "leave out `fn` inside an entity");
      const token = name("a field or a function");
      const next = peek();
      if (token.text === "on" && next.kind === "name") {
        at++;
        need("(");
        const given = is(")") ? undefined : name("a name for the event");
        need(")", "`on` takes one name: `on Damage(hit) { }`");
        const handler = fn(
          { ...next, text: `on_${next.text}` },
          {
            handles: next.text,
            params: given ? [{ name: given.text, pos: given.pos, declared: { pos: next.pos, optional: false, name: next.text } }] : [],
          },
        );
        item.fns.push({ ...handler, owner: item });
        return;
      }
      if (is("(")) {
        item.fns.push({ ...fn(token, { params: params() }), owner: item });
        return;
      }
      const local = token.text === "local" && next.kind === "name";
      const field = local ? name("a field name") : token;
      need(":", "a field is `name: type`, a function is `name() { }`");
      const declared = type();
      item.fields.push({ name: field.text, pos: field.pos, declared, local, ...(eat("=") ? { value: expression() } : {}) });
      eat(",");
    });
    return item;
  }
  /** The kinds of blocks, and `column`, which builds the world. */
  function blocks(called: Token): Item {
    need("size", "write `blocks Land size (128, 64, 128) { }`");
    const size = expression();
    const kinds: BlockKind[] = [];
    const cases = ["air"];
    let column: FnItem | undefined;
    body(() => {
      const token = name("a kind of block, or `column`");
      if (is("(")) {
        if (token.text !== "column")
          throw new Mistake(token.pos, "`blocks` has only one function", "call it `column(x: number, z: number) { }`");
        if (column) throw new Mistake(token.pos, "`column` is here twice");
        column = { ...fn({ ...token, text: `${called.text}_column` }, { params: params() }), fills: true };
        return;
      }
      if (cases.includes(token.text))
        throw new Mistake(token.pos, token.text === "air" ? "`air` is always there" : `\`${token.text}\` is here twice`);
      need("color", "a kind is `sand color (0.8, 0.7, 0.5) surface sand`");
      const kind: BlockKind = { name: token.text, pos: token.pos, color: expression(), surface: "plaster" };
      if (eat("surface")) {
        const surface = name("a surface");
        if (!SURFACES.includes(surface.text))
          throw new Mistake(surface.pos, `there is no surface called \`${surface.text}\``, `there are ${SURFACES.join(", ")}`);
        kind.surface = surface.text;
      }
      if (eat("glow")) kind.glow = expression();
      cases.push(token.text);
      kinds.push(kind);
      if (cases.length > MAX_KINDS) throw new Mistake(token.pos, `there can be at most ${MAX_KINDS - 1} kinds of blocks`);
    });
    if (!column) throw new Mistake(called.pos, "`blocks` needs a `column(x: number, z: number) { }` that builds the world");
    return { k: "enum", name: called.text, pos: called.pos, source, cases, blocks: { size, kinds, column, cells: [] } };
  }
  /** What the game calls its buttons, and the keys that press each of them. */
  function buttons(): Button[] {
    const out: Button[] = [];
    body(() => {
      const button = name("a name for a button");
      if (out.some(other => other.name === button.text)) throw new Mistake(button.pos, `\`${button.text}\` is here twice`);
      if (out.length === MAX_BUTTONS) throw new Mistake(button.pos, `there can be at most ${MAX_BUTTONS} buttons`);
      need(":", "a button is `jump: space`, or with more keys `crouch: left_ctrl, c`");

      const keys: string[] = [];
      do {
        const key = name("a key");
        if (!KEYS.includes(key.text)) throw new Mistake(key.pos, `there is no key called \`${key.text}\``, `there are ${KEYS.join(", ")}`);
        if (keys.length === MAX_KEYS) throw new Mistake(key.pos, `a button can have at most ${MAX_KEYS} keys`);
        keys.push(key.text);
      } while (eat(","));
      out.push({ name: button.text, keys });
    });
    return out;
  }
  function scene(): SceneStep[] {
    const steps: SceneStep[] = [];
    body(() => {
      const token = peek();
      const pos = token.pos;
      if (eat("place")) steps.push({ k: "place", pos, position: expression() });
      else if (eat("block")) {
        const center = expression();
        need("size", "a block is `block (x, y, z) size (x, y, z) color (r, g, b)`");
        const size = expression();
        need("color", "a block is `block (x, y, z) size (x, y, z) color (r, g, b)`");
        steps.push({ k: "block", pos, center, size, color: expression() });
      } else if (eat("for")) {
        const variable = name("a name");
        need("in");
        steps.push({ k: "count", pos, name: variable.text, at: variable.pos, ...range(), body: scene() });
      } else throw new Mistake(pos, `expected \`block\`, \`place\` or \`for\` but found ${quote(token)}`);
    });
    return steps;
  }
  function item(): Item {
    const word = peek();
    if (word.kind !== "name" || !TOP.includes(word.text)) {
      const hint = matches(word, "}")
        ? "there is one `}` too many above"
        : ["function", "def", "func"].includes(word.text)
          ? "did you mean `fn`?"
          : ["let", "var"].includes(word.text)
            ? "did you mean `const`?"
            : "";
      throw new Mistake(word.pos, `expected ${TOP.slice(0, -1).join(", ")} or scene but found ${quote(word)}`, hint);
    }
    at++;
    const called = name(`a name for this ${word.text}`);
    const base = { name: called.text, pos: called.pos, source };
    switch (word.text) {
      case "const": {
        need(":", "a const needs a type, like `const RUN: m/s = 6`");
        const declared = type();
        need("=");
        return { k: "const", ...base, declared, value: expression() };
      }
      case "fn":
        return fn(called, { params: params() });
      case "enum": {
        const cases: string[] = [];
        list(() => {
          const one = name("a case");
          if (cases.includes(one.text)) throw new Mistake(one.pos, `\`${one.text}\` is in this enum twice`);
          cases.push(one.text);
        });
        if (cases.length === 0) throw new Mistake(called.pos, "an enum needs at least one case");
        return { k: "enum", ...base, cases };
      }
      case "struct":
        return { k: "struct", ...base, fields: fields("a struct") };
      case "event":
        return { k: "event", ...base, fields: fields("an event") };
      case "entity":
        return entity(called);
      case "controls":
        return { k: "controls", ...base, buttons: buttons() };
      case "blocks":
        return blocks(called);
      default:
        return { k: "scene", ...base, steps: scene(), places: [], blocks: [] };
    }
  }

  const out: Parsed = { items: [], mistakes: [], broken: [] };
  while (raw().kind !== "end") {
    const start = at;
    try {
      out.items.push(item());
    } catch (error) {
      if (!(error instanceof Mistake)) throw error;
      out.mistakes.push(error);
      const broken = tokens[start + 1];
      if (TOP.includes(tokens[start]!.text) && broken?.kind === "name") out.broken.push(broken.text);
      if (at === start) at++;
      while (raw().kind !== "end" && !(startsLine(raw()) && TOP.includes(raw().text))) at++;
    }
  }
  return out;
}
