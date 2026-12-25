// Lines through a body around which clothes go. Each knows for every place on a sheet where to look for the skin from, and the other way
// around: which place on the sheet a point in space belongs to.
import { add, cross, dot, length, scale, subtract, unit, type Vector3 } from "../../scene/authoring/vectors.ts";

export interface Look {
  /** On the line. */
  from: Vector3;
  /** Away from it. */
  way: Vector3;
}

export interface Spot {
  /** Metres along the line. */
  along: number;
  /** From 0 to 1. It begins in front, and goes to the left of the body. */
  around: number;
  far: number;
}

export interface Way {
  long: number;
  look(along: number, around: number): Look;
  spot(at: Vector3): Spot;
}

/** Along arms, legs and feet. `front` says where a sheet begins. */
export function throughJoints(joints: Vector3[], front: Vector3): Way {
  const parts = joints
    .slice(1)
    .map((end, i) => ({ begin: joints[i]!, way: unit(subtract(end, joints[i]!)), long: length(subtract(end, joints[i]!)) }));
  const begins = parts.map((_, i) => parts.slice(0, i).reduce((sum, part) => sum + part.long, 0));
  const long = parts.reduce((sum, part) => sum + part.long, 0);
  /** So much before and after a joint the rings turn from one bone to the next. */
  const soft = 0.08;

  const wayAt = (along: number): Vector3 => {
    let way = parts[0]!.way;
    for (let i = 1; i < parts.length; i++) {
      const share = Math.min(1, Math.max(0, (along - begins[i]! + soft) / (2 * soft)));
      way = unit(add(scale(way, 1 - share), scale(parts[i]!.way, share)));
    }
    return way;
  };
  const placeAt = (along: number): Vector3 => {
    let i = parts.length - 1;
    while (i > 0 && along < begins[i]!) i -= 1;
    return add(parts[i]!.begin, scale(parts[i]!.way, along - begins[i]!));
  };
  const axes = (along: number) => {
    const way = wayAt(along);
    const ahead = unit(subtract(front, scale(way, dot(front, way))));
    return { ahead, aside: cross(ahead, way) };
  };

  return {
    long,
    look(along, around) {
      const { ahead, aside } = axes(along);
      const angle = around * 2 * Math.PI;
      return { from: placeAt(along), way: add(scale(ahead, Math.cos(angle)), scale(aside, Math.sin(angle))) };
    },
    spot(at) {
      let along = 0;
      let nearest = Infinity;
      parts.forEach((part, i) => {
        const first = i === 0 ? -Infinity : 0;
        const last = i === parts.length - 1 ? Infinity : part.long;
        const on = Math.min(last, Math.max(first, dot(subtract(at, part.begin), part.way)));
        const far = length(subtract(at, add(part.begin, scale(part.way, on))));
        if (far >= nearest) return;
        nearest = far;
        along = begins[i]! + on;
      });
      // Near a joint the rings are turned, which moves a point to another one.
      for (let i = 0; i < 12; i++) along += dot(subtract(at, placeAt(along)), wayAt(along)) * 0.6;
      const { ahead, aside } = axes(along);
      const way = subtract(at, placeAt(along));
      return { along, around: turnOf(dot(way, aside), dot(way, ahead)), far: length(way) };
    },
  };
}

/** Around a trunk, from the collar down. Over the shoulders the rays fan out from one point in the chest. */
export function throughTrunk(collar: { at: Vector3; tilt: number; wide: number }, chest: Vector3, hem: number): Way {
  const steepest = (around: number): number => {
    const angle = around * 2 * Math.PI;
    const ahead = Math.cos(angle) * collar.wide;
    const goal: Vector3 = [collar.at[0] + Math.sin(angle) * collar.wide, collar.at[1] - collar.tilt * ahead, collar.at[2] + ahead];
    const [x, y, z] = subtract(goal, chest);
    return Math.atan2(y, Math.hypot(x, z));
  };
  /** As if the shoulders were so far away. */
  const usual = 0.19;
  const cap = usual * steepest(0.25);

  return {
    long: cap + chest[1] - hem,
    look(along, around) {
      const angle = around * 2 * Math.PI;
      const flat: Vector3 = [Math.sin(angle), 0, Math.cos(angle)];
      if (along >= cap) return { from: [chest[0], chest[1] - (along - cap), chest[2]], way: flat };
      const up = steepest(around) * (1 - along / cap);
      return { from: chest, way: add(scale(flat, Math.cos(up)), [0, Math.sin(up), 0]) };
    },
    spot(at) {
      const [x, y, z] = subtract(at, chest);
      const around = turnOf(x, z);
      if (y <= 0) return { along: cap - y, around, far: Math.hypot(x, z) };
      const up = Math.atan2(y, Math.hypot(x, z));
      return { along: cap * (1 - up / steepest(around)), around, far: Math.hypot(x, y, z) };
    },
  };
}

function turnOf(aside: number, ahead: number): number {
  const turn = Math.atan2(aside, ahead) / (2 * Math.PI);
  return turn < 0 ? turn + 1 : turn;
}
