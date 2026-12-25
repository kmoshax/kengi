// Reads the body of MakeHuman: a mesh with a small cube around each joint, and the weights that say which bones hold each point. Both files
// say themselves that they are CC0.
import { readFileSync } from "node:fs";
import { type Vector3 } from "../../scene/authoring/vectors.ts";
import { middle } from "./regions.ts";
import { readGroups } from "./shapes.ts";
import { type Joints } from "./skeleton.ts";
import { type Holds, type Naked } from "./body.ts";

/** Its unit is a tenth of a metre, and its feet are below zero. */
const metre = 10;
/** Its picture covers so many times as much skin as the one of a face, and begins beside it. */
const picture = { size: 6.5, begin: 2 };

/** The bones in its weights, our names for them, and where in the mesh each one begins. */
const middleBones: [theirs: string, ours: string, joint: string][] = [
  ["pelvis", "hips", "joint-pelvis"],
  ["spine_01", "spine", "joint-spine-4"],
  ["spine_02", "chest", "joint-spine-3"],
  ["spine_03", "upperChest", "joint-spine-2"],
  ["neck_01", "neck", "joint-neck"],
  ["head", "head", "joint-head"],
];
const sideBones: typeof middleBones = [
  ["thigh", "UpperLeg", "upper-leg"],
  ["calf", "LowerLeg", "knee"],
  ["foot", "Foot", "ankle"],
  ["ball", "Toes", "foot-1"],
  ["clavicle", "Shoulder", "clavicle"],
  ["upperarm", "UpperArm", "shoulder"],
  ["lowerarm", "LowerArm", "elbow"],
  ["hand", "Hand", "hand"],
  ...["Metacarpal", "Proximal", "Distal"].map((part, i): (typeof middleBones)[number] => [
    `thumb_0${i + 1}`,
    `Thumb${part}`,
    `finger-1-${i + 1}`,
  ]),
  ...["index", "middle", "ring", "pinky"].flatMap((finger, f) =>
    ["Proximal", "Intermediate", "Distal"].map((part, i): (typeof middleBones)[number] => [
      `${finger}_0${i + 1}`,
      `${["Index", "Middle", "Ring", "Little"][f]}${part}`,
      `finger-${f + 2}-${i + 1}`,
    ]),
  ),
];
const bones = [
  ...middleBones,
  ...(["left", "right"] as const).flatMap(side =>
    sideBones.map(([theirs, ours, joint]) => [`${theirs}_${side[0]}`, side + ours, `joint-${side[0]}-${joint}`] as const),
  ),
];

type Weights = { weights: Record<string, [point: number, share: number][]> };

export function readMakeHuman(folder: string): Naked {
  const shape = readGroups(`${folder}/base.obj`);
  const points = shape.points.map(value => value / metre);
  const middleOf = (group: string): Vector3 => {
    const corners = [
      ...new Set(
        shape.groups
          .get(group)!
          .flat()
          .map(([point]) => point),
      ),
    ];
    return middle(corners.map(point => [points[point * 3]!, points[point * 3 + 1]!, points[point * 3 + 2]!]));
  };
  const ground = middleOf("joint-ground")[1];
  for (let i = 1; i < points.length; i += 3) points[i]! -= ground;

  const joints: Joints = new Map(bones.map(([, ours, joint]) => [ours, middleOf(joint)]));
  for (const side of ["left", "right"]) {
    ["Index", "Middle", "Ring", "Little"].forEach((finger, f) =>
      joints.set(`${side}${finger}End`, middleOf(`joint-${side[0]}-finger-${f + 2}-4`)),
    );
  }

  return {
    points,
    places: shape.places.map(value => value * picture.size + picture.begin),
    polygons: shape.groups.get("body")!,
    joints,
    holds: readHolds(`${folder}/weights.game_engine.json`, points.length / 3),
    eyes: { left: middleOf("helper-l-eye"), right: middleOf("helper-r-eye") },
  };
}

function readHolds(path: string, count: number): Holds[] {
  const holds: Holds[] = Array.from({ length: count }, () => ({}));
  const { weights }: Weights = JSON.parse(readFileSync(path, "utf8"));
  for (const [theirs, ours] of bones) for (const [point, share] of weights[theirs]!) holds[point]![ours] = share;
  return holds;
}
