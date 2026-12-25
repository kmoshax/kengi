// Whoever fights for the allies, in the winter of 1944: a field jacket over a wool shirt, wool trousers in high boots, a belt with ten pouches on
// straps, and a steel helmet.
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

const sateen: Stuff = { scan: { name: "rough_linen", wide: 0.16 }, color: [0.37, 0.37, 0.27] };
const wool: Stuff = { scan: { name: "poly_wool_herringbone", wide: 0.3 }, color: [0.4, 0.35, 0.24] };
const flannel: Stuff = { scan: { name: "rough_linen", wide: 0.3 }, color: [0.44, 0.39, 0.27] };
const webbing: Stuff = { scan: { name: "rough_linen", wide: 0.12 }, color: [0.52, 0.49, 0.36] };
const russet: Stuff = { scan: { name: "brown_leather", wide: 0.3 }, color: [0.3, 0.19, 0.12] };
const rubber: Stuff = { surface: "plaster", color: [0.13, 0.12, 0.11] };
const steel: Stuff = { surface: "plaster", color: [0.25, 0.26, 0.18] };
const horn: Stuff = { surface: "plaster", color: [0.2, 0.19, 0.12] };

const sole = 0.028;
const sides = ["left", "right"] as const;
/** The part of a ring where something is that lies on this side. */
const on = (side: "left" | "right", around: number) => (side === "left" ? around : 1 - around);

const allies: Outfit = {
  raised: sole,
  dress(body: Dressing) {
    const boots = { left: boot(body, "left", russet, rubber, 0.29, sole), right: boot(body, "right", russet, rubber, 0.29, sole) };

    const trousers = body.start(wool);
    for (const side of sides) {
      const leg = body.leg(side);
      const top = leg.long - 0.115;
      cloth(trousers, leg, both(body.skin(`${side}Leg`), body.worn(...boots[side])), {
        from: -0.02,
        to: top,
        gap: 0.012,
        around: along => (along > top - 0.03 ? 1 : 1.24 - 0.04 * (along / top)),
        along: along => (along > 0.3 ? 1.13 : 1.02),
        tied: along => (along > top - 0.012 ? 0.014 : undefined),
        sewn: along => along < 0.03,
        stiff: 0.72,
      });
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

    const jacket = body.start(sateen);
    const trunk = body.trunk(0.735, { wide: 0.074, tilt: 0.55 });
    const waist = Dressing.alongTo(trunk, 1.03);
    const coat = cloth(jacket, trunk, both(body.skin("trunk"), body.worn(trousers)), {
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
        to: arm.long + 0.012,
        cell: 0.008,
        gap: 0.011,
        around: (along: number) => 1.24 - 0.1 * (along / arm.long),
        along: (along: number) => (along > 0.05 ? 1.14 : 1),
        tied: (along: number) => (along > arm.long - 0.045 ? 0.02 : undefined),
        sewn: (along: number) => along < 0.02,
        stiff: 0.7,
      };
      const sleeve = cloth(jacket, arm, body.skin(`${side}Arm`), cut, 0.025, sewnOn);
      patch(jacket, sleeve, [arm.long - 0.018, 0.5], [0.24, 0.05], 0.003);
    }
    collar(jacket, coat, { stand: 0.035, fall: 0.065, points: 0.025, open: 0.045 });

    const front = (trunk.long - 0.02) / 2;
    patch(jacket, coat, [front + 0.02, 0.012], [0.055, trunk.long - 0.03], 0.003);
    for (const side of sides) {
      for (const [along, size] of [
        [0.27, [0.135, 0.15]],
        [waist + 0.17, [0.165, 0.19]],
      ] as const) {
        const spot: Spot = [along, on(side, size[0] < 0.15 ? 0.125 : 0.14)];
        patch(jacket, coat, spot, [...size], 0.005, 0.002);
        patch(jacket, coat, [along - size[1] / 2 + 0.025, spot[1]], [size[0] + 0.008, 0.062], 0.004, 0.006);
      }
    }
    const knobs = body.start(horn);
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

    const eyes = body.naked.eyes;
    const crown = body.start(steel);
    turned(
      crown,
      {
        at: [0, (eyes.left[1] + eyes.right[1]) / 2 + 0.022, eyes.left[2] - 0.088],
        right: [-1, 0, 0],
        up: [0, 0.07, 0.9975],
        out: [0, 0.9975, -0.07],
        holds: { head: 1 },
      },
      shell,
      56,
      [1, 1.16],
    );
  },
};

export default allies;

/** The helmet from its top over the rim and back inside. */
const shell: [number, number][] = [
  [0, 0.152],
  [0.022, 0.1505],
  [0.044, 0.146],
  [0.064, 0.138],
  [0.082, 0.126],
  [0.097, 0.11],
  [0.108, 0.091],
  [0.116, 0.07],
  [0.121, 0.048],
  [0.1245, 0.026],
  [0.128, 0.008],
  [0.1335, -0.004],
  [0.139, -0.01],
  [0.1405, -0.0115],
  [0.1395, -0.013],
  [0.133, -0.008],
  [0.125, 0.004],
  [0.119, 0.025],
  [0.112, 0.06],
  [0.098, 0.095],
  [0.06, 0.13],
];
