// The bones of somebody 1.70 m tall who stands with the arms down, looking along z. A head alone needs them too: it is carried by them.
import { type Vector3 } from "../../scene/authoring/vectors.ts";
import { smooth } from "./regions.ts";

export type Bone = { name: string; parent?: string; at: Vector3 };

const spine: Bone[] = [
  { name: "hips", at: [0, 0.93, -0.01] },
  { name: "spine", parent: "hips", at: [0, 1.04, -0.02] },
  { name: "chest", parent: "spine", at: [0, 1.18, -0.03] },
  { name: "neck", parent: "chest", at: [0, 1.4, -0.06] },
  { name: "head", parent: "neck", at: [0, 1.52, -0.015] },
];

/** On the left. The right side mirrors them. */
const limbs: Bone[] = [
  { name: "UpperLeg", parent: "hips", at: [0.085, 0.88, 0] },
  { name: "LowerLeg", parent: "UpperLeg", at: [0.09, 0.48, 0.01] },
  { name: "Foot", parent: "LowerLeg", at: [0.09, 0.08, -0.02] },
  { name: "Shoulder", parent: "chest", at: [0.03, 1.4, -0.03] },
  { name: "UpperArm", parent: "Shoulder", at: [0.16, 1.42, -0.03] },
  { name: "LowerArm", parent: "UpperArm", at: [0.42, 1.42, -0.03] },
  { name: "Hand", parent: "LowerArm", at: [0.66, 1.42, -0.03] },
];

const isLimb = (name: string) => limbs.some(limb => limb.name === name);

export function bonesOf(leftEye: Vector3, rightEye: Vector3): Bone[] {
  const both = (["left", "right"] as const).flatMap(side =>
    limbs.map(({ name, parent, at: [x, y, z] }) => ({
      name: side + name,
      parent: isLimb(parent!) ? side + parent : parent!,
      at: [side === "left" ? x : -x, y, z] as Vector3,
    })),
  );
  return [...spine, { name: "leftEye", parent: "head", at: leftEye }, { name: "rightEye", parent: "head", at: rightEye }, ...both];
}

/** How much the chest, the neck and the head hold a place on the skin. */
export function holdsAt([, y, z]: Vector3): Record<string, number> {
  // The chin belongs to the head, however low it is, and the nape to the neck.
  const byHead = smooth(1.418, 1.503, y + 0.55 * z);
  const byNeck = (1 - byHead) * smooth(1.375, 1.43, y + 0.2 * z);
  return { head: byHead, neck: byNeck, chest: 1 - byHead - byNeck };
}
