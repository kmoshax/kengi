// Whoever fights for the allies, in the summer of 1944. From far away one knows them by a short pale jacket, pale leggings, a pack with a
// blanket on the back, and a round helmet. Beside that there are a wool shirt, wool trousers, and a belt with ten pouches on straps.
import { scale } from "../../../engine/scene/authoring/vectors.ts";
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

const poplin: Stuff = { scan: { name: "rough_linen", wide: 0.16 }, color: [0.6, 0.55, 0.41] };
const wool: Stuff = { scan: { name: "poly_wool_herringbone", wide: 0.3 }, color: [0.43, 0.36, 0.24] };
const flannel: Stuff = { scan: { name: "rough_linen", wide: 0.3 }, color: [0.44, 0.39, 0.27] };
const webbing: Stuff = { scan: { name: "rough_linen", wide: 0.12 }, color: [0.5, 0.48, 0.34] };
const canvas: Stuff = { scan: { name: "rough_linen", wide: 0.2 }, color: [0.6, 0.57, 0.44] };
const blanket: Stuff = { scan: { name: "poly_wool_herringbone", wide: 0.25 }, color: [0.38, 0.34, 0.24] };
const russet: Stuff = { scan: { name: "brown_leather", wide: 0.3 }, color: [0.3, 0.19, 0.12] };
const rubber: Stuff = { surface: "plaster", color: [0.13, 0.12, 0.11] };
const steel: Stuff = { surface: "plaster", color: [0.3, 0.3, 0.2] };
const horn: Stuff = { surface: "plaster", color: [0.2, 0.19, 0.12] };

const sole = 0.028;
const leggingTop = 0.36;
/** The jacket ends right below the belt. */
const hem = 0.91;
const sides = ["left", "right"] as const;
/** The part of a ring where something is that lies on this side. */
const on = (side: "left" | "right", around: number) => (side === "left" ? around : 1 - around);

/** Four faces that are nobody's. */
const people: Somebody[] = [
  {
    mix: [0.6, -1.2, 0.4, 0.8, -1.5, 0.7, 0.9, -0.6, 1.1, -0.4, 0.8, -1.0],
    features: {
      tone: 0.24,
      freckles: 0.1,
      blush: 0.55,
      oil: 0.45,
      iris: [0.075, 0.095, 0.11],
      hair: [0.075, 0.04, 0.022],
      beard: 0.45,
      age: 0.35,
      dirt: 0.5,
    },
  },
  {
    mix: [2.0, -1.3, 1.5, -1.9, 1.0, 1.7, -1.1, 0.6, -1.4, 1.2, 0.5, -0.9],
    features: {
      tone: 0.42,
      freckles: 0,
      blush: 0.4,
      oil: 0.65,
      iris: [0.07, 0.045, 0.02],
      hair: [0.018, 0.012, 0.009],
      beard: 0.9,
      age: 0.7,
      dirt: 0.4,
    },
  },
  {
    mix: [-1.8, 1.9, -1.0, 1.4, 1.9, -1.3, 0.8, -1.6, 0.9, -1.1, 1.3, 0.7],
    features: {
      tone: 0.13,
      freckles: 0.8,
      blush: 0.85,
      oil: 0.35,
      iris: [0.06, 0.1, 0.07],
      hair: [0.17, 0.06, 0.02],
      beard: 0.1,
      age: 0,
      dirt: 0.7,
    },
  },
  {
    mix: [0.8, 1.5, 2.1, 1.1, -1.9, -1.0, 1.9, 1.3, -1.2, 1.6, -0.7, 1.0],
    features: {
      tone: 0.3,
      freckles: 0.15,
      blush: 0.6,
      oil: 0.7,
      iris: [0.05, 0.06, 0.03],
      hair: [0.06, 0.05, 0.042],
      beard: 0.65,
      age: 1,
      dirt: 0.45,
    },
  },
];

const allies: Outfit = {
  people,
  raised: sole,
  dress(body: Dressing) {
    // The seat. The legs hang out of it, in the same cloth.
    const seat = body.start(wool);
    const hips = body.trunk(0.84);
    cloth(seat, hips, body.skin("trunk"), {
      from: Dressing.alongTo(hips, 1.08),
      to: hips.long,
      gap: 0.005,
      spans: () => true,
      seconds: 0,
    });

    // One for each leg, so that a boot feels only its own.
    const trousers = { left: body.start(wool), right: body.start(wool) };
    const leggings = body.start(canvas);
    const knobs = body.start(horn);
    for (const side of sides) {
      const leg = body.leg(side);
      const tucked = Dressing.alongTo(leg, leggingTop + 0.012);
      cloth(trousers[side], leg, body.skin(`${side}Leg`), {
        from: -0.02,
        to: Dressing.alongTo(leg, leggingTop - 0.14),
        gap: 0.012,
        around: along => (along > tucked ? 1.02 : 1.26 - 0.04 * (along / tucked)),
        along: along => (along > 0.3 && along < tucked ? 1.14 : 1.02),
        tied: along => (along > tucked ? 0.006 : undefined),
        sewn: along => along < 0.03,
        stiff: 0.72,
      });

      const boots = boot(body, side, russet, rubber, 0.2, sole);
      const under = both(body.limb(`${side}Leg`), body.worn(trousers[side], ...boots));
      const top = Dressing.alongTo(leg, leggingTop);
      const legging = cloth(leggings, leg, under, {
        from: top,
        to: Dressing.alongTo(leg, 0.115),
        cell: 0.007,
        gap: 0.006,
        around: () => 1.05,
        along: () => 1.06,
        sewn: along => along < top + 0.01,
        stiff: 0.85,
      });
      // It is laced on the outside.
      const outside = on(side, 0.25);
      patch(leggings, legging, [(top + leg.long) / 2 - 0.012, outside], [0.032, leggingTop - 0.15], 0.002);
      for (let i = 0; i < 7; i++) button(knobs, moved(standOn(legging, [top + 0.025 + i * 0.022, outside]), 0.002), 0.004, 0.003);
    }

    const shirt = body.start(flannel);
    const inner = cloth(shirt, body.trunk(1.2, { wide: 0.058, tilt: 0.45 }), body.skin("trunk"), {
      from: 0,
      to: 0.13,
      gap: 0.003,
      around: () => 1.02,
      along: () => 1,
      seconds: 0.1,
    });
    collar(shirt, inner, { stand: 0.03, fall: 0.045, points: 0.03, open: 0.03 });

    const jacket = body.start(poplin);
    const trunk = body.trunk(hem, { wide: 0.074, tilt: 0.55 });
    const waist = Dressing.alongTo(trunk, 1.03);
    const coat = cloth(jacket, trunk, both(body.skin("trunk"), body.worn(seat, trousers.left, trousers.right)), {
      from: 0,
      to: trunk.long,
      gap: 0.011,
      around: along => (along < waist ? 1.13 : 1.1),
      along: along => (along > 0.13 && along < waist ? 1.1 : 1.01),
      spans: along => along > 0.2,
      tied: along => (Math.abs(along - waist) < 0.03 ? 0.013 : undefined),
      // At the collar, and where the sleeves begin.
      sewn: (along, around) => along < 0.03 || (along < 0.2 && Math.abs(Math.abs(around - 0.5) - 0.25) < 0.07),
      stiff: 0.72,
    });
    const sewnOn = { over: body.worn(jacket), until: 0.13 };
    for (const side of sides) {
      const arm = body.arm(side);
      const cut = {
        from: -0.055,
        to: arm.long + 0.004,
        cell: 0.008,
        gap: 0.008,
        around: (along: number) => 1.24 - 0.1 * (along / arm.long),
        along: (along: number) => (along > 0.05 ? 1.1 : 1),
        tied: (along: number) => (along > arm.long - 0.05 ? 0.005 : undefined),
        sewn: (along: number) => along < 0.02,
        stiff: 0.7,
      };
      const sleeve = cloth(jacket, arm, body.limb(`${side}Arm`), cut, 0.025, sewnOn);
      patch(jacket, sleeve, [arm.long - 0.018, 0.5], [0.24, 0.05], 0.003);
    }
    collar(jacket, coat, { stand: 0.035, fall: 0.065, points: 0.025, open: 0.045 });

    const front = (trunk.long - 0.02) / 2;
    patch(jacket, coat, [front + 0.02, 0.012], [0.055, trunk.long - 0.03], 0.003);
    // Two pockets that open aslant, right above the belt.
    for (const side of sides) patch(jacket, coat, [waist - 0.1, on(side, 0.14)], [0.028, 0.14], 0.003);
    for (let along = 0.085; along < trunk.long - 0.05; along += 0.085) {
      if (Math.abs(along - waist) > 0.035) button(knobs, moved(standOn(coat, [along, 0.012]), 0.003), 0.0095, 0.0055);
    }

    const gear = coat.bridged(14);
    const over = body.worn(jacket);
    const web = body.start(webbing);
    band(
      web,
      gear,
      over,
      [0, 0.125, 0.25, 0.375, 0.5, 0.625, 0.75, 0.875].map((around): Spot => [waist, around]),
      0.057,
      0.004,
      true,
    );
    for (const side of sides) {
      band(
        web,
        gear,
        over,
        [
          [waist, 0.11],
          [0.3, 0.1],
          [0.13, 0.13],
          [0.045, 0.22],
          [0.12, 0.42],
          [0.3, 0.46],
          [waist, 0.47],
        ].map(([along, around]): Spot => [along!, on(side, around!)]),
        0.03,
        0.003,
      );
      for (let i = 0; i < 5; i++) {
        const stand = standOn(gear, [waist + 0.006, on(side, 0.065 + i * 0.062)], true);
        box(web, moved(stand, 0.004), [0.062, 0.098, 0.034], 0.007, 0.006);
        box(web, moved(stand, 0.034, 0.024), [0.064, 0.052, 0.009], 0.004, 0.003);
        button(knobs, moved(stand, 0.047, 0.006), 0.006, 0.004);
      }
    }
    box(web, moved(standOn(gear, [waist, 0], true), 0.004), [0.05, 0.05, 0.008], 0.003);

    // On the back: a haversack, a blanket in a roll across it, and a spade below.
    const pack = body.start(canvas);
    const back = standOn(gear, [0.24, 0.5], true);
    box(pack, moved(back, 0.006, -0.03), [0.27, 0.3, 0.1], 0.03, 0.02);
    box(pack, moved(back, 0.1, 0.05), [0.25, 0.14, 0.022], 0.01, 0.006);
    for (const aside of [-0.07, 0.07]) box(web, moved(back, 0.106, -0.05, aside), [0.024, 0.2, 0.012], 0.003);
    const roll = moved(back, 0.05, 0.165);
    turned(body.start(blanket), { ...roll, at: roll.at, right: scale(roll.out, -1), out: roll.right }, bedroll, 24);
    for (const aside of [-0.09, 0.09]) box(web, moved(roll, 0.062, -0.005, aside), [0.024, 0.09, 0.008], 0.003);

    const eyes = body.naked.eyes;
    const stand: Stand = {
      at: [0, (eyes.left[1] + eyes.right[1]) / 2 + 0.034, eyes.left[2] - 0.088],
      right: [-1, 0, 0],
      up: [0, 0.07, 0.9975],
      out: [0, 0.9975, -0.07],
      holds: { head: 1 },
    };
    turned(body.start(steel), stand, shell, 56, [1, 1.17]);
    const liner = body.start(webbing);
    turned(liner, stand, lining, 40, [1, 1.17]);
    chinStrap(liner, body, 0.018);
  },
};

export default allies;

/** A blanket that is rolled up, from the middle of one end to that of the other. */
const bedroll: [number, number][] = [
  [0, 0.185],
  [0.04, 0.188],
  [0.055, 0.183],
  [0.062, 0.165],
  [0.064, 0.09],
  [0.061, 0],
  [0.064, -0.09],
  [0.062, -0.165],
  [0.055, -0.183],
  [0.04, -0.188],
  [0, -0.185],
];

/** The helmet from its top over the rim and back inside. The rim is lowest at the sides and behind. */
function shell(angle: number): [number, number][] {
  const fromFront = Math.abs(angle - Math.PI) / Math.PI;
  const rim = -0.012 - 0.02 * smooth(0.15, 0.5, fromFront);
  const side: [number, number][] = [
    [0.107, 0.042],
    [0.1095, 0.022],
    [0.112, 0.006],
    [0.117, -0.005],
    [0.1225, -0.0105],
    [0.1235, -0.012],
    [0.1225, -0.0135],
    [0.117, -0.009],
    [0.1095, 0.002],
    [0.1045, 0.02],
  ];
  const down = (high: number) => high + (rim + 0.012) * smooth(0.06, 0, high);
  return [
    [0, 0.1235],
    [0.02, 0.122],
    [0.039, 0.118],
    [0.057, 0.1105],
    [0.073, 0.1],
    [0.086, 0.087],
    [0.095, 0.074],
    [0.102, 0.059],
    ...side.map(([far, high]): [number, number] => [far, down(high)]),
    [0.099, 0.05],
    [0.087, 0.075],
    [0.055, 0.103],
  ];
}

/** The band inside of it that rests on the head. */
const lining: [number, number][] = [
  [0.1, 0.045],
  [0.094, 0.03],
  [0.089, 0.012],
  [0.0885, -0.001],
  [0.0905, -0.002],
  [0.1, 0.012],
];
