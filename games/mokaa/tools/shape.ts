// Reads what stands around in the original levels: a .tik describes it, a .skd has its triangles, a .skc how its bones stand.
import { add, scale, type Vector2, type Vector3 } from "../../../engine/scene/authoring/vectors.ts";
import { float, int, rows, text, vector } from "./binary.ts";
import type { Point } from "./cells.ts";
import type { Packs } from "./packs.ts";

export interface Shape {
  /** By the name of what it is made of. `bones` has the one that holds each point. */
  surfaces: { name: string; shader: string; points: Point[]; bones: string[]; indices: number[] }[];
}

interface Description {
  scale: number;
  shape: string;
  pose: string;
  /** What each surface of the shape is made of. */
  shaders: Map<string, string>;
}

export type Quaternion = [number, number, number, number];

interface Bone {
  name: string;
  turn: Quaternion;
  position: Vector3;
}

/** A bone that says itself where it is and how it is turned. Others are worked out from their neighbours. */
const FREE_BONE = 1;

/** Two shapes of the expansions have the older kind, "SKL ". */
const SHAPE = "SKMD";
const POSE_VERSION = 13;
/** Shapes are drawn lying down, and nearly all of them stand up like this. */
const UPRIGHT: Quaternion = [0.5, 0.5, 0.5, -0.5];

/** Nothing for a thing that has no shape, such as the shine around a lamp. `packed` is how all bones are turned when the file that says it
 * is of the packed kind. */
export async function shapeOf(packs: Packs, model: string, packed?: Quaternion): Promise<Shape | undefined> {
  const path = model.startsWith("models/") ? model : `models/${model}`;
  if (!packs.has(path)) return undefined;

  const description = describe(await packs.text(path));
  if (!description || !packs.has(description.shape) || !packs.has(description.pose)) return undefined;

  const pose = poseIn(viewOf(await packs.bytes(description.pose)));
  return readShape(viewOf(await packs.bytes(description.shape)), pose, description, packed);
}

function describe(tik: string): Description | undefined {
  const shaders = new Map<string, string>();
  let [size, path, shape, pose] = [1, "", "", ""];
  for (const line of tik
    .toLowerCase()
    .replaceAll(/\/\/.*/g, "")
    .split("\n")) {
    const [first, second = "", third, fourth = ""] = line.trim().split(/\s+/);
    if (first === "scale") size = Number(second);
    if (first === "path") path = second;
    if (first === "skelmodel") shape ||= `${path}/${second}`;
    if (first === "surface" && third === "shader") shaders.set(second, fourth);
    if (second.endsWith(".skc")) pose ||= `${path}/${second}`;
  }
  return shape && pose ? { scale: size, shape, pose, shaders } : undefined;
}

/** How each bone stands in the first picture of a movement. Nothing when the file is of the packed kind, which is not read. */
function poseIn(data: DataView): Map<string, Quaternion> | undefined {
  if (int(data, 4) !== POSE_VERSION) return undefined;

  const names = rows(new DataView(data.buffer, data.byteOffset + int(data, 40), int(data, 36) * 32), 32, (view, at) => text(view, at, 32));
  const values = 48 + 44;
  return new Map(
    names.map((name, i) => {
      const at = int(data, values) + i * 16;
      return [name, [0, 4, 8, 12].map(offset => float(data, at + offset)) as Quaternion];
    }),
  );
}

function readShape(
  data: DataView,
  pose: Map<string, Quaternion> | undefined,
  description: Description,
  packed?: Quaternion,
): Shape | undefined {
  if (text(data, 0, 4) !== SHAPE) return undefined;

  const [surfaceCount, boneCount] = [int(data, 72), int(data, 76)];
  if (!pose && !packed && boneCount > 1) return undefined;

  const [first, turn] = [int(data, 80), packed ?? UPRIGHT];
  const bones = pose ? readBones(data, first, boneCount, pose) : boneNames(data, first, boneCount).map(name => turned(name, turn));
  if (!bones) return undefined;

  const surfaces: Shape["surfaces"] = [];
  let at = int(data, 84);
  for (let i = 0; i < surfaceCount; i++) {
    const name = text(data, at + 4, 64).toLowerCase();
    const [triangles, points] = [int(data, at + 68), int(data, at + 72)];
    surfaces.push({
      name,
      shader: description.shaders.get(name) ?? "",
      ...readPoints(data, at + int(data, at + 84), points, bones, description.scale),
      indices: Array.from({ length: triangles * 3 }, (_, corner) => int(data, at + int(data, at + 80) + corner * 4)),
    });
    at += int(data, at + 92);
  }
  return { surfaces };
}

function readBones(data: DataView, start: number, count: number, pose: Map<string, Quaternion>): Bone[] | undefined {
  const known = new Map<string, Bone>();
  const bones: Bone[] = [];
  let at = start;
  for (let i = 0; i < count; i++) {
    const [name, parentName] = [text(data, at, 32), text(data, at + 32, 32)];
    const [turn, position] = [pose.get(`${name} rot`), pose.get(`${name} pos`)];
    if (int(data, at + 64) !== FREE_BONE || !turn || !position) return undefined;

    const own: Bone = { ...turned(name.trim(), turn), position: position.slice(0, 3) as Vector3 };
    const parent = known.get(parentName);
    const bone = parent ? { name: own.name, turn: multiply(parent.turn, own.turn), position: placeOn(parent, own.position) } : own;
    known.set(name, bone);
    bones.push(bone);
    at += int(data, at + 80);
  }
  return bones;
}

function boneNames(data: DataView, start: number, count: number): string[] {
  const names: string[] = [];
  for (let at = start; names.length < count; at += int(data, at + 80)) names.push(text(data, at, 32).trim());
  return names;
}

/** They write the angle the other way round. */
function turned(name: string, [x, y, z, w]: Quaternion): Bone {
  return { name, turn: [x, y, z, -w], position: [0, 0, 0] };
}

/** Each point is told where it is from every bone that pulls at it. */
function readPoints(data: DataView, start: number, count: number, bones: Bone[], size: number): { points: Point[]; bones: string[] } {
  const points: Point[] = [];
  const holders: string[] = [];
  let at = start;
  for (let i = 0; i < count; i++) {
    const [weights, morphs] = [int(data, at + 20), int(data, at + 24)];
    const uv: Vector2 = [float(data, at + 12), float(data, at + 16)];
    let normal = vector(data, at);
    let position: Vector3 = [0, 0, 0];
    at += 28 + morphs * 16;

    for (let j = 0; j < weights; j++, at += 20) {
      const bone = bones[int(data, at)]!;
      position = add(position, scale(placeOn(bone, vector(data, at + 8)), float(data, at + 4)));
      if (j > 0) continue;
      normal = rotate(bone.turn, normal);
      holders.push(bone.name);
    }
    points.push({ position: scale(position, size), normal, uv });
  }
  return { points, bones: holders };
}

function placeOn(bone: Bone, place: Vector3): Vector3 {
  return add(rotate(bone.turn, place), bone.position);
}

function rotate([x, y, z, w]: Quaternion, [a, b, c]: Vector3): Vector3 {
  const [i, j, k] = [2 * (y * c - z * b), 2 * (z * a - x * c), 2 * (x * b - y * a)];
  return [a + w * i + y * k - z * j, b + w * j + z * i - x * k, c + w * k + x * j - y * i];
}

function multiply([ax, ay, az, aw]: Quaternion, [bx, by, bz, bw]: Quaternion): Quaternion {
  return [
    aw * bx + ax * bw + ay * bz - az * by,
    aw * by - ax * bz + ay * bw + az * bx,
    aw * bz + ax * by - ay * bx + az * bw,
    aw * bw - ax * bx - ay * by - az * bz,
  ];
}

function viewOf(bytes: Uint8Array): DataView {
  return new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
}
