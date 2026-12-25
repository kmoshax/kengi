// Whoever fights for the axis, in the winter of 1944: a tunic of grey wool with four pockets, trousers that end in high boots, a leather
// belt with six pouches on straps, and a steel helmet that covers the ears and the neck. It bears no signs.
import {
  band,
  both,
  boot,
  box,
  button,
  cloth,
  collar,
  Dressing,
  moved,
  patch,
  standOn,
  turned,
  type Outfit,
  type Spot,
  type Stuff,
} from "../../../engine/vrm/authoring/clothes.ts";
import { smooth } from "../../../engine/vrm/authoring/regions.ts";

const wool: Stuff = { scan: { name: "poly_wool_herringbone", wide: 0.3 }, color: [0.33, 0.36, 0.32] };
const facing: Stuff = { scan: { name: "poly_wool_herringbone", wide: 0.2 }, color: [0.2, 0.25, 0.22] };
const trouserWool: Stuff = { scan: { name: "poly_wool_herringbone", wide: 0.3 }, color: [0.35, 0.36, 0.35] };
const black: Stuff = { scan: { name: "brown_leather", wide: 0.3 }, color: [0.11, 0.1, 0.095] };
const rubber: Stuff = { surface: "plaster", color: [0.1, 0.09, 0.08] };
const steel: Stuff = { surface: "plaster", color: [0.26, 0.29, 0.26] };
const zinc: Stuff = { surface: "metal", color: [0.4, 0.41, 0.39] };

const sole = 0.028;
const bootTop = 0.37;
const sides = ["left", "right"] as const;
/** The part of a ring where something is that lies on this side. */
const on = (side: "left" | "right", around: number) => (side === "left" ? around : 1 - around);

const axis: Outfit = {
  raised: sole,
  dress(body: Dressing) {
    // One for each leg, so that a boot feels only its own.
    const trousers = { left: body.start(trouserWool), right: body.start(trouserWool) };
    for (const side of sides) {
      const leg = body.leg(side);
      const end = Dressing.alongTo(leg, bootTop - 0.2);
      const tucked = Dressing.alongTo(leg, bootTop + 0.015);
      cloth(trousers[side], leg, body.skin(`${side}Leg`), {
        from: -0.02,
        to: end,
        gap: 0.01,
        around: along => (along > tucked ? 1.02 : 1.2 - 0.04 * (along / end)),
        along: along => (along > 0.3 && along < tucked ? 1.14 : 1.02),
        tied: along => (along > tucked ? 0.006 : undefined),
        sewn: along => along < 0.03,
        stiff: 0.72,
      });
    }
    for (const side of sides) boot(body, side, black, rubber, bootTop, sole, both(body.skin(`${side}Leg`), body.worn(trousers[side])));

    const tunic = body.start(wool);
    const trunk = body.trunk(0.78, { wide: 0.068, tilt: 0.4 });
    const waist = Dressing.alongTo(trunk, 1.03);
    const coat = cloth(tunic, trunk, both(body.skin("trunk"), body.worn(trousers.left, trousers.right)), {
      from: 0,
      to: trunk.long,
      gap: 0.01,
      around: along => (along < waist ? 1.08 : 1.12),
      along: along => (along > 0.13 && along < waist ? 1.06 : 1.01),
      spans: along => along > 0.2,
      tied: along => (Math.abs(along - waist) < 0.03 ? 0.011 : undefined),
      sewn: (along, around) => along < 0.03 || (along < 0.2 && Math.abs(Math.abs(around - 0.5) - 0.25) < 0.07),
      stiff: 0.78,
    });
    const sewnOn = { over: body.worn(tunic), until: 0.13 };
    for (const side of sides) {
      const arm = body.arm(side);
      const cut = {
        from: -0.055,
        to: arm.long + 0.008,
        cell: 0.008,
        gap: 0.01,
        around: (along: number) => 1.2 - 0.08 * (along / arm.long),
        along: (along: number) => (along > 0.05 ? 1.11 : 1),
        sewn: (along: number) => along < 0.02,
        stiff: 0.74,
      };
      const sleeve = cloth(tunic, arm, body.skin(`${side}Arm`), cut, 0.025, sewnOn);
      patch(tunic, sleeve, [arm.long - 0.05, 0.5], [0.2, 0.1], 0.003);
    }
    collar(body.start(facing), coat, { stand: 0.034, fall: 0.05, points: 0.022, open: 0.022 });

    const front = (trunk.long - 0.02) / 2;
    patch(tunic, coat, [front + 0.02, 0.012], [0.05, trunk.long - 0.03], 0.003);
    const knobs = body.start(zinc);
    for (const side of sides) {
      for (const [along, size] of [
        [0.25, [0.12, 0.14]],
        [waist + 0.145, [0.15, 0.17]],
      ] as const) {
        const spot: Spot = [along, on(side, size[0] < 0.14 ? 0.12 : 0.135)];
        const flap = along - size[1] / 2 + 0.025;
        patch(tunic, coat, spot, [...size], 0.005, 0.002);
        // The fold that lets the pocket grow.
        patch(tunic, coat, [along + 0.015, spot[1]], [0.035, size[1] - 0.04], 0.003, 0.006);
        patch(tunic, coat, [flap, spot[1]], [size[0] + 0.008, 0.058], 0.004, 0.008);
        button(knobs, moved(standOn(coat, [flap + 0.014, spot[1]]), 0.012), 0.0085, 0.005);
      }
    }
    for (let along = 0.045; along < waist + 0.12; along += 0.098) {
      if (Math.abs(along - waist) > 0.035) button(knobs, moved(standOn(coat, [along, 0.012]), 0.003), 0.0095, 0.0055);
    }

    const gear = coat.bridged(14);
    const over = body.worn(tunic);
    const belt = body.start(black);
    const ring = [0, 0.125, 0.25, 0.375, 0.5, 0.625, 0.75, 0.875].map((around): Spot => [waist, around]);
    band(belt, gear, over, ring, 0.045, 0.004, true);
    for (const side of sides) {
      const strap = [
        [waist, 0.14],
        [0.3, 0.115],
        [0.13, 0.13],
        [0.045, 0.22],
        [0.12, 0.4],
        [0.24, 0.49],
        [waist, 0.495],
      ].map(([along, around]): Spot => [along!, on(side, around!)]);
      band(belt, gear, over, strap, 0.026, 0.003);
      for (let i = 0; i < 3; i++) {
        const stand = standOn(gear, [waist + 0.004, on(side, 0.095 + i * 0.058)], true);
        box(belt, moved(stand, 0.004), [0.054, 0.07, 0.03], 0.006, 0.003);
        box(belt, moved(stand, 0.028, 0.017), [0.056, 0.042, 0.01], 0.004, 0.003);
        box(belt, moved(stand, 0.036, -0.012), [0.014, 0.04, 0.004], 0.0015);
      }
    }
    box(knobs, moved(standOn(gear, [waist, 0], true), 0.004), [0.062, 0.046, 0.006], 0.0025);

    const eyes = body.naked.eyes;
    turned(
      body.start(steel),
      {
        at: [0, (eyes.left[1] + eyes.right[1]) / 2 + 0.03, eyes.left[2] - 0.086],
        right: [-1, 0, 0],
        up: [0, 0.05, 0.99875],
        out: [0, 0.99875, -0.05],
        holds: { head: 1 },
      },
      shell,
      72,
      [1, 1.16],
    );
  },
};

export default axis;

/** The helmet from its top over the rim and back inside. In front it has a small brim, and from the temples on it reaches down and out. */
function shell(angle: number): [number, number][] {
  const fromFront = Math.abs(angle - Math.PI) / Math.PI;
  const skirt = smooth(0.24, 0.42, fromFront);
  const back = smooth(0.5, 0.95, fromFront);
  const rim = -0.004 - 0.044 * skirt - 0.008 * back;
  const far = 0.138 + 0.002 * skirt + 0.014 * back;
  const step = 0.022 - 0.004 * skirt;
  return [
    [0, 0.146],
    [0.024, 0.1445],
    [0.047, 0.139],
    [0.068, 0.13],
    [0.086, 0.117],
    [0.1, 0.1],
    [0.11, 0.08],
    [0.1165, 0.058],
    [0.12, 0.038],
    [0.1215, step],
    [0.1235 + (far - 0.1235) * 0.2, step + (rim - step) * 0.3],
    [0.1235 + (far - 0.1235) * 0.55, step + (rim - step) * 0.68],
    [far - 0.002, rim + 0.002],
    [far, rim],
    [far - 0.0015, rim - 0.002],
    [far - 0.006, rim + 0.002],
    [0.119, step + (rim - step) * 0.4],
    [0.115, step + 0.01],
    [0.108, 0.07],
    [0.09, 0.1],
    [0.055, 0.13],
  ];
}
