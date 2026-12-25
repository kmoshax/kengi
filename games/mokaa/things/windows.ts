// Windows in their frames, alike on both sides. They stand on the ground around zero and look ahead.
import type { Look } from "../../../engine/scene/authoring/shapes.ts";
import { lying, Thing } from "../../../engine/scene/authoring/thing.ts";
import type { Vector2 } from "../../../engine/scene/authoring/vectors.ts";
import { across, upright, type Size } from "./doors.ts";

export interface Form {
  /** What stays in the wall, and how wide it is. */
  frame: Look;
  border: number;
  /** What can be opened, and its thin bars. */
  sash: Look;
  leaves: number;
  /** Panes beside each other in each leaf. */
  columns: number;
  /** Panes from the bottom to the top, as shares of the height. */
  rows: number[];
  bar: number;
  /** Without one, one sees through it. */
  glass?: Look;
}

const SIDES = [-1, 1];
const SASH = 0.045;

export function evenRows(count: number): number[] {
  return Array.from({ length: count }, () => 1 / count);
}

export function windowOf([wide, high, thick]: Size, form: Form, seed: number): Thing {
  const thing = new Thing(seed);
  const { frame, border, leaves } = form;
  for (const side of SIDES) upright(thing, frame, side * (wide / 2 - border / 2), [0, high], border, thick);
  for (const y of [border / 2, high - border / 2]) across(thing, frame, [border - wide / 2, wide / 2 - border], y, border, thick * 0.98);

  // A thick wall has a window on each of its sides.
  const planes = thick > 0.12 ? SIDES.map(side => side * (thick / 2 - 0.035)) : [0];
  const deep = Math.min(0.036, thick * 0.7);
  const each = (wide - 2 * border) / leaves;
  for (const z of planes) {
    for (let leaf = 0; leaf < leaves; leaf++) {
      const left = border - wide / 2 + leaf * each;
      const part = new Thing(seed + leaf + 1);
      leafOf(part, form, [left, left + each], [border, high - border], deep);
      part.move([0, 0, z]);
      thing.take(part);
    }
  }
  return thing;
}

function leafOf(thing: Thing, form: Form, [left, right]: Vector2, [low, high]: Vector2, deep: number): void {
  const { sash, columns, rows, bar, glass } = form;
  for (const x of [left + SASH / 2, right - SASH / 2]) upright(thing, sash, x, [low, high], SASH - 0.002, deep);
  for (const y of [low + SASH / 2, high - SASH / 2]) across(thing, sash, [left + SASH, right - SASH], y, SASH, deep * 0.96);

  const [inLeft, inRight, inLow, inHigh] = [left + SASH, right - SASH, low + SASH, high - SASH];
  for (let column = 1; column < columns; column++) {
    upright(thing, sash, inLeft + (column / columns) * (inRight - inLeft), [inLow, inHigh], bar, deep * 0.7);
  }
  let share = 0;
  for (const row of rows.slice(0, -1)) {
    share += row;
    across(thing, sash, [inLeft, inRight], inLow + share * (inHigh - inLow), bar, deep * 0.66);
  }

  if (!glass) return;
  const place = lying([(inLeft + inRight) / 2, (inLow + inHigh) / 2, 0], [0, 0, 1], [0, 1, 0]);
  thing.board({ wide: inRight - inLeft, long: inHigh - inLow, thick: 0.004 }, place, glass, { bevel: 0.0005 });
}
