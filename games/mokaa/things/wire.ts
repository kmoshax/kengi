// Barbed wire as armies lay it: long coils on top of each other, and what holds them. The coils go to the right, and stand on zero.
import { Thing } from "../../../engine/scene/authoring/thing.ts";
import { add, cross, scale, subtract, unit, type Vector3 } from "../../../engine/scene/authoring/vectors.ts";
import { GREY_PINE, OLD_IRON } from "./looks.ts";

const COIL = { radius: 0.5, loop: 0.29, steps: 18, wire: 0.0022 };
const BARB = { apart: 0.17, long: 0.036, thick: 0.0018 };
const POST = { radius: 0.045 };

/** Two coils, one on the other, from one place on the right to another. */
export function coils(from: number, to: number, seed: number): Thing {
  const thing = new Thing(seed);
  for (const high of [0.5, 1.5]) addCoil(thing, from, to, high);
  return thing;
}

export function coilsBetweenPosts(from: number, to: number, seed: number): Thing {
  const thing = coils(from + 0.2, to - 0.2, seed);
  addPole(thing, [from + 0.3, -0.39, 0], [from, 2.25, 0]);
  addPole(thing, [to - 0.3, -0.39, 0], [to, 2.25, 0]);
  return thing;
}

export function leaningPost(): Thing {
  const thing = new Thing();
  addPole(thing, [0, -0.19, 0], [-0.58, 2.2, 0]);
  return thing;
}

/** Three poles that are tied together near their upper ends. */
export function threePoles(): Thing {
  const thing = new Thing();
  addPole(thing, [-0.62, -0.06, 0.86], [0.22, 2.16, -0.02]);
  addPole(thing, [0.8, -0.06, 0.06], [-0.03, 2.18, 0.03]);
  addPole(thing, [-0.26, -0.06, -0.78], [0.14, 2.14, 0.15]);
  return thing;
}

function addCoil(thing: Thing, from: number, to: number, high: number): void {
  const loops = Math.round((to - from) / COIL.loop);
  const sizes = Array.from({ length: loops + 2 }, () => COIL.radius * thing.between(0.9, 1.05));
  const moved = Array.from({ length: loops + 2 }, () => COIL.loop * thing.between(-0.35, 0.35));

  const places = Array.from({ length: loops * COIL.steps + 1 }, (_, step): Vector3 => {
    const turns = step / COIL.steps;
    const [loop, share] = [Math.floor(turns), turns % 1];
    const mix = (values: number[]) => values[loop]! * (1 - share) + values[loop + 1]! * share;
    const angle = turns * 2 * Math.PI;
    const far = mix(sizes);
    return [from + turns * ((to - from) / loops) + mix(moved), high + far * Math.sin(angle), far * Math.cos(angle)];
  });
  thing.rod(places, COIL.wire, OLD_IRON, 3);
  addBarbs(thing, places);
}

function addBarbs(thing: Thing, places: Vector3[]): void {
  let left = BARB.apart;
  for (let i = 1; i < places.length; i++) {
    const way = subtract(places[i]!, places[i - 1]!);
    const long = Math.hypot(...way);
    for (; left < long; left += BARB.apart) {
      const at = add(places[i - 1]!, scale(way, left / long));
      const across = unit([thing.between(-1, 1), thing.between(-1, 1), thing.between(-1, 1)]);
      thing.rod([add(at, scale(across, -BARB.long / 2)), add(at, scale(across, BARB.long / 2))], BARB.thick, OLD_IRON, 3);
    }
    left -= long;
  }
}

function addPole(thing: Thing, from: Vector3, to: Vector3): void {
  const way = subtract(to, from);
  const long = Math.hypot(...way);
  const radius = POST.radius;
  const ahead = unit(way);
  const right = unit(cross(ahead, [0, 0, 1]));
  thing.turned(
    [
      [radius * 1.08, 0],
      [radius, long * 0.5],
      [radius * 0.93, long - 0.01],
      [radius * 0.8, long],
      [0, long + 0.004],
    ],
    { at: from, right, up: cross(right, ahead), ahead },
    GREY_PINE,
    { around: 12, dye: thing.between(0.8, 1) },
  );
}
