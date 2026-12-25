// Whoever fights for the axis, in the summer of 1944. From far away one knows them by a long dark tunic, high black boots, a helmet that
// covers the ears and the neck, and a round tin across the back. The belt has six pouches on straps. Nothing bears a sign.
import { add, cross, scale } from "../../../engine/scene/authoring/vectors.ts";
import {
  band,
  both,
  boot,
  box,
  button,
  chinStrap,
  cloth,
  collar,
  Dressing,
  moved,
  patch,
  standOn,
  turned,
  type Outfit,
  type Somebody,
  type Spot,
  type Stand,
  type Stuff,
} from "../../../engine/vrm/authoring/clothes.ts";
import { smooth } from "../../../engine/vrm/authoring/regions.ts";

const wool: Stuff = { scan: { name: "poly_wool_herringbone", wide: 0.3 }, color: [0.3, 0.32, 0.27] };
const facing: Stuff = { scan: { name: "poly_wool_herringbone", wide: 0.2 }, color: [0.15, 0.18, 0.15] };
const trouserWool: Stuff = { scan: { name: "poly_wool_herringbone", wide: 0.3 }, color: [0.28, 0.28, 0.27] };
const black: Stuff = { scan: { name: "brown_leather", wide: 0.3 }, color: [0.11, 0.1, 0.095] };
const rubber: Stuff = { surface: "plaster", color: [0.1, 0.09, 0.08] };
const steel: Stuff = { surface: "plaster", color: [0.22, 0.235, 0.205] };
const canvas: Stuff = { scan: { name: "rough_linen", wide: 0.2 }, color: [0.36, 0.35, 0.29] };
const felt: Stuff = { scan: { name: "poly_wool_herringbone", wide: 0.2 }, color: [0.3, 0.26, 0.2] };
const zinc: Stuff = { surface: "metal", color: [0.4, 0.41, 0.39] };

const sole = 0.028;
const bootTop = 0.37;
const sides = ["left", "right"] as const;
/** The part of a ring where something is that lies on this side. */
const on = (side: "left" | "right", around: number) => (side === "left" ? around : 1 - around);

/** Four faces that are nobody's. */
const people: Somebody[] = [
  {
    mix: [1.5, 0.8, -2.0, 1.3, -1.1, 1.6, 1.0, -1.4, 0.9, 1.1, -0.8, 0.6],
    features: {
      tone: 0.2,
      freckles: 0.1,
      blush: 0.65,
      oil: 0.4,
      iris: [0.08, 0.11, 0.14],
      hair: [0.16, 0.11, 0.055],
      beard: 0.4,
      age: 0.4,
      dirt: 0.55,
    },
  },
  {
    mix: [-2.1, -1.0, 1.3, -1.4, 1.1, 0.8, -1.7, 1.9, -0.9, 0.7, 1.5, -1.2],
    features: {
      tone: 0.33,
      freckles: 0,
      blush: 0.5,
      oil: 0.55,
      iris: [0.06, 0.045, 0.025],
      hair: [0.03, 0.02, 0.013],
      beard: 0.95,
      age: 0.6,
      dirt: 0.4,
    },
  },
  {
    mix: [0.5, -2.0, -0.8, 2.0, 1.5, -1.7, 1.4, 0.6, 1.3, -1.5, -0.6, 1.1],
    features: {
      tone: 0.11,
      freckles: 0.45,
      blush: 0.85,
      oil: 0.3,
      iris: [0.075, 0.095, 0.11],
      hair: [0.22, 0.15, 0.07],
      beard: 0.05,
      age: 0,
      dirt: 0.65,
    },
  },
  {
    mix: [-1.1, 1.6, 1.7, -0.6, -1.6, 2.0, -0.8, -1.8, -1.4, -0.9, 1.2, 1.5],
    features: {
      tone: 0.36,
      freckles: 0,
      blush: 0.45,
      oil: 0.65,
      iris: [0.07, 0.08, 0.05],
      hair: [0.075, 0.068, 0.06],
      beard: 0.7,
      age: 1,
      dirt: 0.5,
    },
  },
];

const axis: Outfit = {
  people,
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
    const trunk = body.trunk(0.7, { wide: 0.068, tilt: 0.4 });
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
        // Buttoned at the wrist.
        tied: (along: number) => (along > arm.long - 0.03 ? 0.006 : undefined),
        sewn: (along: number) => along < 0.02,
        stiff: 0.74,
      };
      const sleeve = cloth(tunic, arm, body.limb(`${side}Arm`), cut, 0.025, sewnOn);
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

    // Across the back a ribbed tin, and at the right a bag of canvas with a flask on it.
    const back = moved(standOn(gear, [waist - 0.05, 0.5], true), 0.062, 0.02);
    const aslant = 0.42;
    const long = add(scale(back.right, Math.cos(aslant)), scale(back.up, Math.sin(aslant)));
    const tin = body.start(steel);
    turned(tin, { ...back, right: back.out, up: cross(long, back.out), out: long }, ribbed, 24);
    const bag = standOn(gear, [waist + 0.11, on("right", 0.36)]);
    box(body.start(canvas), moved(bag, 0.004), [0.19, 0.2, 0.05], 0.02, 0.01);
    const flask = moved(bag, 0.085, 0.01);
    turned(body.start(felt), { ...flask, right: flask.right, up: scale(flask.out, -1), out: flask.up }, bottle, 20, [1, 0.6]);

    const eyes = body.naked.eyes;
    const stand: Stand = {
      at: [0, (eyes.left[1] + eyes.right[1]) / 2 + 0.03, eyes.left[2] - 0.088],
      right: [-1, 0, 0],
      up: [0, 0.05, 0.99875],
      out: [0, 0.99875, -0.05],
      holds: { head: 1 },
    };
    turned(body.start(steel), stand, shell, 72, [1, 1.18]);
    const liner = body.start(black);
    turned(liner, stand, lining, 40, [1, 1.18]);
    chinStrap(liner, body, 0.016);
  },
};

export default axis;

/** A tin with ribs, from the middle of its lid to that of its bottom. */
const ribbed: [number, number][] = [
  [0, 0.14],
  [0.05, 0.14],
  [0.056, 0.136],
  [0.0565, 0.1],
  [0.053, 0.097],
  ...[0.07, 0.04, 0.01, -0.02, -0.05, -0.08].flatMap((high): [number, number][] => [
    [0.0525, high + 0.012],
    [0.0555, high + 0.006],
    [0.0555, high - 0.006],
    [0.0525, high - 0.012],
  ]),
  [0.053, -0.128],
  [0.047, -0.134],
  [0, -0.134],
];

const bottle: [number, number][] = [
  [0, 0.135],
  [0.018, 0.134],
  [0.02, 0.112],
  [0.03, 0.105],
  [0.055, 0.085],
  [0.064, 0.05],
  [0.064, -0.04],
  [0.055, -0.07],
  [0, -0.078],
];

/** The helmet from its top over the rim and back inside. In front it has a small brim, and from the temples on it reaches down and out. */
function shell(angle: number): [number, number][] {
  const fromFront = Math.abs(angle - Math.PI) / Math.PI;
  const skirt = smooth(0.24, 0.42, fromFront);
  const back = smooth(0.5, 0.95, fromFront);
  const rim = -0.006 - 0.05 * skirt - 0.008 * back;
  const far = 0.12 + 0.006 * skirt + 0.012 * back;
  const step = 0.016 - 0.004 * skirt;
  return [
    [0, 0.121],
    [0.024, 0.1195],
    [0.046, 0.114],
    [0.065, 0.105],
    [0.081, 0.092],
    [0.093, 0.076],
    [0.101, 0.058],
    [0.1055, 0.04],
    [0.1075, 0.026],
    [0.1085, step],
    [0.1105 + (far - 0.1105) * 0.2, step + (rim - step) * 0.3],
    [0.1105 + (far - 0.1105) * 0.55, step + (rim - step) * 0.68],
    [far - 0.002, rim + 0.002],
    [far, rim],
    [far - 0.0015, rim - 0.002],
    [far - 0.006, rim + 0.002],
    [0.1065, step + (rim - step) * 0.4],
    [0.103, step + 0.01],
    [0.098, 0.055],
    [0.082, 0.083],
    [0.05, 0.104],
  ];
}

/** The band inside of it that rests on the head. */
const lining: [number, number][] = [
  [0.099, 0.045],
  [0.094, 0.03],
  [0.089, 0.012],
  [0.0885, 0.001],
  [0.0905, 0],
  [0.099, 0.012],
];
