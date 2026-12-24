// The syntax tree. The parser makes it, the checker fills in types and what names mean, the writer reads it.
import type { Unit } from "./lexer.ts";
import { showUnit } from "./lexer.ts";

export type Source = { readonly name: string; readonly text: string };

export type Type =
  | { k: "num"; n: 1 | 2 | 3; unit: Unit }
  | { k: "bool" }
  | { k: "enum"; name: string }
  | { k: "struct"; name: string }
  | { k: "id"; of: string }
  | { k: "optional"; of: Type }
  /** Another entity, read-only. Only one from a loop knows its own id. */
  | { k: "entity"; name: string; loop: boolean }
  | { k: "nothing" }
  /** Something was wrong here and has been reported. */
  | { k: "bad" };

export const num = (n: 1 | 2 | 3 = 1, unit: Unit = {}): Type => ({ k: "num", n, unit });

export function show(type: Type): string {
  switch (type.k) {
    case "num": {
      const unit = showUnit(type.unit);
      return type.n === 1 ? unit : unit === "number" ? `vec${type.n}` : `vec${type.n}<${unit}>`;
    }
    case "id":
      return `id<${type.of}>`;
    case "optional":
      return `${show(type.of)}?`;
    case "enum":
    case "struct":
    case "entity":
      return type.name;
    case "bool":
    case "nothing":
    case "bad":
      return type.k;
  }
}

/** A type as written. `name` and `id` still need to be looked up. */
export type TypeNode = { pos: number; optional: boolean } & ({ type: Type } | { name: string } | { idOf: string });

export type Local = {
  name: string;
  pos: number;
  type: Type;
  kind: "let" | "var" | "parameter" | "loop" | "binding";
  /** The number of a loop in a scene. It fits any unit, like a literal. */
  plain: boolean;
  reads: number;
  changed: boolean;
  /** Its name in Zig, chosen by the writer. */
  zig: string;
};

export type Meaning = { k: "field" } | { k: "local"; local: Local } | { k: "const"; item: ConstItem } | { k: "case" } | { k: "builtin" };

export type Init = { name: string; pos: number; value: Expr };
export type Condition = { k: "test"; value: Expr } | { k: "let"; name: string; pos: number; value: Expr; local?: Local };

export type Expr = { pos: number; type?: Type } & (
  | { k: "number"; text: string; unit?: Unit }
  | { k: "bool"; value: boolean }
  | { k: "none" }
  | { k: "name"; name: string; meaning?: Meaning }
  | { k: "vector"; parts: Expr[] }
  | { k: "dot"; of: Expr; name: string; at: number }
  | { k: "call"; name: string; args: Expr[]; target?: FnItem }
  /** Player[some_id] */
  | { k: "read"; entity: string; id: Expr }
  /** Damage { amount: 5 } */
  | { k: "new"; name: string; fields: Init[] }
  | { k: "unary"; op: "-" | "!"; of: Expr }
  | { k: "binary"; op: string; at: number; left: Expr; right: Expr }
  | { k: "if"; condition: Condition; then: Expr; else: Expr }
  | { k: "match"; of: Expr; arms: Init[] }
);

export type Statement = { pos: number } & (
  | { k: "let"; name: string; at: number; mutable: boolean; declared?: TypeNode; value: Expr; local?: Local }
  | { k: "assign"; op: string; at: number; target: Expr; value: Expr }
  | { k: "call"; call: Expr }
  | { k: "if"; condition: Condition; then: Statement[]; else?: Statement[] }
  | { k: "each"; name: string; at: number; entity: string; entityAt: number; body: Statement[]; local?: Local }
  | { k: "count"; name: string; at: number; from: Expr; to: Expr; body: Statement[]; local?: Local }
  | { k: "return"; value?: Expr }
  | { k: "break" | "continue" | "remove" }
  | { k: "send"; event: Expr; target: Expr; entity?: string }
  | { k: "spawn"; value: Expr }
);

export type Param = { name: string; pos: number; declared: TypeNode; local?: Local };
export type FieldNode = { name: string; pos: number; declared: TypeNode; value?: Expr; local: boolean; type?: Type };

type ItemBase = { name: string; pos: number; source: Source };
export type ConstItem = ItemBase & { k: "const"; declared: TypeNode; value: Expr; type?: Type };
export type FnItem = ItemBase & {
  k: "fn";
  params: Param[];
  result?: TypeNode;
  body: Statement[];
  /** Where the closing bracket is. */
  end: number;
  owner?: EntityItem;
  /** `on Event(name)` */
  handles?: string;
  resultType: Type;
  calls: { to: FnItem; pos: number }[];
  /** Changes the world, directly or through a function it calls. */
  changes: boolean;
  /** Draws, directly or through a function it calls. */
  draws: boolean;
  /** `column` of `blocks`, the only place for `layer`. */
  fills?: boolean;
};
/** One kind of block. The `value` is filled in by the checker. */
export type BlockKind = { name: string; pos: number; color: Expr; surface: string; glow?: Expr; value?: { color: number[]; glow: number } };
/** `blocks Land size (x, y, z) { }` is an enum of its kinds, with the world they make up. */
export type World = { size: Expr; kinds: BlockKind[]; column: FnItem; cells: number[] };
export type EnumItem = ItemBase & { k: "enum"; cases: string[]; blocks?: World };
export type StructItem = ItemBase & { k: "struct" | "event"; fields: FieldNode[] };
export type EntityItem = ItemBase & { k: "entity"; capacity: number; controlled: boolean; fields: FieldNode[]; fns: FnItem[] };
export type SceneStep = { pos: number } & (
  | { k: "place"; position: Expr }
  | { k: "block"; center: Expr; size: Expr; color: Expr }
  | { k: "count"; name: string; at: number; from: Expr; to: Expr; body: SceneStep[]; local?: Local }
);
export type Block = { center: number[]; size: number[]; color: number[] };
export type SceneItem = ItemBase & { k: "scene"; steps: SceneStep[]; places: number[][]; blocks: Block[] };
export type Button = { name: string; keys: string[] };
export type ControlsItem = ItemBase & { k: "controls"; buttons: Button[] };
export type Item = ConstItem | FnItem | EnumItem | StructItem | EntityItem | SceneItem | ControlsItem;
