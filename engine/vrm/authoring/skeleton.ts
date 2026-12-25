// The bones of somebody. They rest standing with the arms out and the palms down, as VRM wants it, while the skin may have been made around
// arms that hang and fingers that are bent: each bone knows how it lay in the skin.
import { add, cross, dot, length, scale, subtract, unit, type Vector3 } from "../../scene/authoring/vectors.ts";

/** Which way x, y and z of a bone point. */
export type Turn = [x: Vector3, y: Vector3, z: Vector3];
export interface Bone {
  name: string;
  parent?: string;
  /** Where it rests. */
  at: Vector3;
  /** Where it lay in the skin, and how. */
  inSkin: { at: Vector3; turn: Turn };
}

/** Where the joints are in the skin, by the name of the bone that begins there. The ends of fingers and feet have names of their own. */
export type Joints = Map<string, Vector3>;

const unturned: Turn = [
  [1, 0, 0],
  [0, 1, 0],
  [0, 0, 1],
];
const spine = ["hips", "spine", "chest", "upperChest", "neck", "head"];
const fingers = ["Index", "Middle", "Ring", "Little"];
const fingerParts = ["Proximal", "Intermediate", "Distal"];
const thumbParts = ["Metacarpal", "Proximal", "Distal"];

export function skeletonOf(joints: Joints, eyes: { left: Vector3; right: Vector3 }): Bone[] {
  const bones: Bone[] = [];
  const place = (name: string) => joints.get(name)!;
  const put = (name: string, parent: string | undefined, at: Vector3, turn: Turn = unturned, inSkin = place(name)) => {
    bones.push({ name, parent, at, inSkin: { at: inSkin, turn } });
    return at;
  };

  spine.forEach((name, i) => put(name, spine[i - 1], place(name)));
  for (const side of ["left", "right"] as const) put(`${side}Eye`, "head", eyes[side], unturned, eyes[side]);
  for (const side of ["left", "right"] as const) {
    addLeg(side);
    addArm(side, side === "left" ? 1 : -1);
  }
  return bones;

  function addLeg(side: string): void {
    const [hip, knee, ankle, ball] = ["UpperLeg", "LowerLeg", "Foot", "Toes"].map(part => place(side + part)) as Vector3[];
    const from = (a: Vector3, b: Vector3) => legTurn(unit(subtract(b, a)));
    const restingKnee = subtract(put(`${side}UpperLeg`, "hips", hip!, from(hip!, knee!)), [0, length(subtract(knee!, hip!)), 0]);
    put(`${side}LowerLeg`, `${side}UpperLeg`, restingKnee, from(knee!, ankle!));
    const restingAnkle = put(`${side}Foot`, `${side}LowerLeg`, [restingKnee[0], ankle![1], restingKnee[2]]);
    put(`${side}Toes`, `${side}Foot`, add(restingAnkle, subtract(ball!, ankle!)));
  }

  /** `out` is 1 for the left arm, which points along x, and -1 for the right one. */
  function addArm(side: string, out: number): void {
    const [shoulder, elbow, wrist] = ["UpperArm", "LowerArm", "Hand"].map(part => place(side + part)) as Vector3[];
    put(`${side}Shoulder`, "upperChest", place(`${side}Shoulder`));

    // An elbow bends forward around an axis that points up while the arms are out.
    const upper = unit(subtract(elbow!, shoulder!));
    const lower = unit(subtract(wrist!, elbow!));
    const hinge = scale(unit(cross(upper, lower)), -out);
    const along = (way: Vector3, up: Vector3) => turnTo(scale(way, out), up);
    const restingElbow = add(put(`${side}UpperArm`, `${side}Shoulder`, shoulder!, along(upper, hinge)), [
      out * length(subtract(elbow!, shoulder!)),
      0,
      0,
    ]);
    put(`${side}LowerArm`, `${side}UpperArm`, restingElbow, along(lower, hinge));
    const restingWrist = add(restingElbow, [out * length(subtract(wrist!, elbow!)), 0, 0]);

    // The first finger is in front while the palm is down.
    const knuckle = (finger: string) => place(`${side}${finger}Proximal`);
    const ahead = subtract(knuckle("Index"), knuckle("Little"));
    const handWay = unit(subtract(knuckle("Middle"), wrist!));
    const hand = along(handWay, scale(cross(ahead, handWay), out));
    put(`${side}Hand`, `${side}LowerArm`, restingWrist, hand);

    const inHand = (at: Vector3) => hand.map(axis => dot(axis, subtract(at, wrist!))) as Vector3;
    for (const finger of fingers) {
      let resting = add(restingWrist, inHand(knuckle(finger)));
      fingerParts.forEach((part, i) => {
        const here = place(`${side}${finger}${part}`);
        const next = place(`${side}${finger}${fingerParts[i + 1] ?? "End"}`);
        put(
          `${side}${finger}${part}`,
          i === 0 ? `${side}Hand` : `${side}${finger}${fingerParts[i - 1]}`,
          resting,
          along(unit(subtract(next, here)), hand[1]),
        );
        resting = add(resting, [out * length(subtract(next, here)), 0, 0]);
      });
    }
    thumbParts.forEach((part, i) => {
      const name = `${side}Thumb${part}`;
      put(name, i === 0 ? `${side}Hand` : `${side}Thumb${thumbParts[i - 1]}`, add(restingWrist, inHand(place(name))), hand);
    });
  }
}

/** x along `x`, and y as near to `up` as that allows. */
function turnTo(x: Vector3, up: Vector3): Turn {
  const y = unit(subtract(up, scale(x, dot(up, x))));
  return [x, y, cross(x, y)];
}

/** A leg points down, and its knee ahead. */
function legTurn(down: Vector3): Turn {
  const y = scale(down, -1);
  const x = unit(cross(y, [0, 0, 1]));
  return [x, y, cross(x, y)];
}

/** What brings a point from the skin into the space of the bone, column by column. */
export function inverseOf({ inSkin: { at, turn } }: Bone): number[] {
  const columns = [0, 1, 2].flatMap(k => [...turn.map(axis => axis[k]!), 0]);
  return [...columns, ...turn.map(axis => -dot(axis, at)), 1];
}
