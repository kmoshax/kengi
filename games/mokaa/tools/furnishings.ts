// Which furniture of ours stands for which model of the original, as large as that is and as far from its zero.
import type { Look } from "../../../engine/scene/authoring/shapes.ts";
import type { Thing } from "../../../engine/scene/authoring/thing.ts";
import * as furniture from "../things/furniture.ts";
import type { Chair, Column, Size } from "../things/furniture.ts";
import * as looks from "../things/looks.ts";
import { arcPath, flour, sandbags, type Course } from "../things/sacks.ts";
import { fuseBox, hedgehog, pew, spool } from "../things/yard.ts";

type Maker = (variant: number) => Thing;

const { OAK, WAXED_OAK, STAINED_PINE, PINE, WALNUT, GREY_STEEL, FIELD_STEEL, BLACK_IRON, CANVAS, LINEN, GREY_WOOL, RED_WOOL, LEATHER } =
  looks;

const DOOR: Column = { share: 1, front: "door" };
const HOLE: Column = { share: 1.1, front: "nothing" };

function drawers(count: number, share = 1): Column {
  return { share, front: "drawers", count };
}

/** Moves the middle of what it makes to the right and back. */
function off(right: number, back: number, make: Maker): Maker {
  return variant => {
    const thing = make(variant);
    thing.move([right, 0, back]);
    return thing;
  };
}

function chair(form: Chair, look: Look): Maker {
  return variant => furniture.chair(form, look, variant);
}

function chest(size: Size, look: Look, columns: Column[], foot = 0.09, over = 0.02): Maker {
  return variant => furniture.chest(size, { look, columns, foot, over }, variant);
}

function table(size: Size, look: Look, form: Parameters<typeof furniture.table>[3] = {}): Maker {
  return variant => furniture.table(size, look, variant, form);
}

function wall(course: Course): Maker {
  return variant => sandbags(course, 1.02, looks.SACKING, variant);
}

/** Down to the ground at both ends. */
const bothEnds = (share: number) => Math.min(1, 0.2 + 5 * Math.min(share, 1 - share));

const ROUND_CHAIR: Chair = { wide: 0.43, ahead: 0.2, behind: 0.2, lean: 0.06, seat: 0.5, high: 0.98, back: "rail", isRound: true };

export const FURNISHINGS: Record<string, Maker> = {
  "furniture/simplechair.tik": chair({ wide: 0.43, ahead: 0.14, behind: 0.27, lean: 0.06, seat: 0.5, high: 1.04, back: "rail" }, PINE),
  "furniture/grillchair.tik": chair({ wide: 0.46, ahead: 0.26, behind: 0.18, lean: 0.08, seat: 0.53, high: 1.1, back: "slats" }, WAXED_OAK),
  "furniture/bunkerchair.tik": off(0, 0.03, chair(ROUND_CHAIR, PINE)),
  "furniture/interrogationchair.tik": chair(ROUND_CHAIR, STAINED_PINE),
  "furniture/cardchair.tik": chair({ ...ROUND_CHAIR, isRound: false, cloth: LEATHER }, WAXED_OAK),
  "furniture/woodchair.tik": chair({ wide: 0.47, ahead: 0.21, behind: 0.22, lean: 0.09, seat: 0.46, high: 1.15, back: "panel" }, WALNUT),
  "furniture/luxurychair.tik": chair(
    { wide: 0.53, ahead: 0.31, behind: 0.21, lean: 0.08, seat: 0.47, high: 1.06, back: "slats", cloth: RED_WOOL },
    WALNUT,
  ),
  "furniture/armchairposh.tik": off(0, 0.34, variant => furniture.coveredChair([0.77, 1.28, 0.78], 0.62, RED_WOOL, WALNUT, variant)),
  "furniture/stoolposh.tik": variant => furniture.stool([0.42, 0.77], WALNUT, variant, RED_WOOL),
  "furniture/simplestool.tik": variant => furniture.stool([0.42, 0.5], PINE, variant),
  "static/loveseat.tik": off(-0.035, 0.09, variant => furniture.armchair([2.06, 0.9, 0.97], 0.45, LEATHER, WALNUT, variant)),

  "furniture/table.tik": off(0, 0.065, table([1.36, 0.91, 0.75], OAK)),
  "static/square_table.tik": table([1.16, 0.93, 1.16], OAK),
  "static/bunkertable.tik": table([1.59, 0.98, 1.03], PINE, { apron: 0.08, hasRail: true }),
  "static/night_stand.tik": table([0.51, 0.85, 0.51], WALNUT, { apron: 0.12, leg: 0.045 }),
  "static/bunkerbench.tik": off(0, 0.02, variant => furniture.bench([2.01, 0.44, 0.44], PINE, variant)),

  "static/dresser.tik": off(0, 0.015, chest([1.9, 0.96, 0.63], WAXED_OAK, [DOOR, drawers(3, 1.2), DOOR])),
  "static/cabinet_large.tik": chest([1.68, 2.05, 0.6], WALNUT, [DOOR, DOOR, DOOR], 0.12, 0.05),
  "static/cabinet_dark.tik": off(-0.02, -0.085, chest([1.38, 1.93, 0.63], WALNUT, [DOOR, DOOR], 0.12, 0.06)),
  "static/cabinet_small.tik": off(-0.01, 0.06, chest([0.72, 1.02, 0.34], WAXED_OAK, [DOOR, DOOR], 0.07)),
  "static/bookcase.tik": off(0.01, -0.025, chest([1.04, 2.14, 0.47], WAXED_OAK, [{ share: 1, front: "shelves", count: 6 }], 0.05)),
  "static/bshelf-tall-thin.tik": chest([0.66, 2.13, 0.38], WALNUT, [{ share: 1, front: "shelves", count: 6 }], 0.05),
  "static/bunkershelves.tik": chest([1.38, 1.99, 0.46], PINE, [{ share: 1, front: "shelves", count: 5 }], 0.1, 0),
  "static/desk.tik": off(0, 0.01, chest([1.21, 0.99, 0.64], WAXED_OAK, [drawers(3), HOLE, drawers(3)], 0.11, 0.03)),
  "static/large_desk.tik": off(
    0.01,
    0.02,
    chest([2.48, 1.02, 0.98], WALNUT, [drawers(4), { ...HOLE, share: 1.3 }, drawers(4)], 0.13, 0.03),
  ),
  "static/metaldesk.tik": off(
    0,
    -0.02,
    chest([2.22, 0.97, 0.86], FIELD_STEEL, [drawers(3), { ...HOLE, share: 1.6 }, drawers(3)], 0.15, 0.02),
  ),

  "static/locker.tik": variant => furniture.steelCabinet([0.43, 1.87, 0.4], FIELD_STEEL, variant, 0),
  "static/bigfilecabinet.tik": off(-0.01, -0.31, variant => furniture.steelCabinet([0.48, 1.75, 0.61], GREY_STEEL, variant, 4)),
  "static/smallfilecabinet.tik": off(-0.01, -0.31, variant => furniture.steelCabinet([0.49, 0.96, 0.61], GREY_STEEL, variant, 2)),

  "static/sandbag_link_main.tik": off(
    0,
    0.045,
    wall({
      path: [
        [-1.02, 0],
        [1.02, 0],
      ],
      heightAt: () => 1,
    }),
  ),
  "static/sandbag_link_topcap.tik": off(
    0,
    0.025,
    wall({
      path: [
        [0.52, 0],
        [-0.52, 0],
      ],
      heightAt: share => 1.15 - share,
    }),
  ),
  "static/sandbag_link_bottomcap.tik": off(
    0,
    0.025,
    wall({
      path: [
        [-0.5, 0],
        [0.5, 0],
      ],
      heightAt: share => 1.15 - share,
    }),
  ),
  "static/sandbag_small_semicircle.tik": wall({ path: arcPath(1.25, 13, 167, [-0.05, 0.6]), heightAt: bothEnds }),
  "static/sandbag_large_semicircle.tik": wall({ path: arcPath(1.62, -6, 186, [-0.05, 0.72]), heightAt: bothEnds }),
  "static/sandbag_rightangle.tik": wall({
    path: [
      [2.05, -1.5],
      [-1.44, -1.5],
      [-1.44, 1.98],
    ],
    heightAt: bothEnds,
  }),
  "static/flourbag-stack.tik": variant => flour(3, LINEN, variant),
  "static/flourbag-single.tik": variant => flour(1, LINEN, variant),
  "static/hedgehog.tik": variant => hedgehog(looks.OLD_IRON, variant),
  "static/churchpew.tik": off(0, -0.05, variant => pew([2.16, 1.3, 0.94], OAK, variant)),
  "static/static_cablespool_full.tik": variant => spool(PINE, looks.RUBBER, variant),
  "static/static_electricbox1.tik": variant => fuseBox(GREY_STEEL, variant),

  "static/cot.tik": variant => furniture.cot([0.74, 0.42, 1.91], PINE, CANVAS, variant),
  "static/bunkbed.tik": off(-0.015, -0.085, variant =>
    furniture.bed(
      [0.95, 0, 2.43],
      {
        look: PINE,
        isSteel: false,
        beds: [0.36, 1.12, 1.9],
        headHigh: 2.39,
        footHigh: 1.85,
        blanket: GREY_WOOL,
        pillow: LINEN,
        pillows: 1,
      },
      variant,
    ),
  ),
  "static/single_bed.tik": off(0, -0.045, variant =>
    furniture.bed(
      [1.24, 0, 2.55],
      { look: WAXED_OAK, isSteel: false, beds: [0.58], headHigh: 1.21, footHigh: 1.12, blanket: GREY_WOOL, pillow: LINEN, pillows: 1 },
      variant,
    ),
  ),
  "static/bigbed.tik": off(0, 0.445, variant =>
    furniture.bed(
      [2.14, 0, 2.45],
      { look: WALNUT, isSteel: false, beds: [0.8], headHigh: 1.48, footHigh: 1.18, blanket: RED_WOOL, pillow: LINEN, pillows: 2 },
      variant,
    ),
  ),
  "static/singlemetalbed.tik": off(0, 0.13, variant =>
    furniture.bed(
      [1, 0, 2.04],
      { look: BLACK_IRON, isSteel: true, beds: [0.52], headHigh: 0.94, footHigh: 0.94, blanket: GREY_WOOL, pillow: LINEN, pillows: 1 },
      variant,
    ),
  ),
};
