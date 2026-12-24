#!/usr/bin/env bun
// Turns a VRM character, version 0.x or 1.0, into a .kengi model:  bun tools/vrm.ts <in.vrm> <out.kengi>
// Both versions come out the same: facing -z, with MToon 1.0 materials, springs, constraints, expressions and look-at.
import { Bytes, putVertex, writePack, type V3 } from "./pack.ts";
import { readPng } from "./png.ts";
import { bc7, half } from "./texture.ts";

const [input, output] = process.argv.slice(2);
if (!input || !output) {
  console.error("bun tools/vrm.ts <in.vrm> <out.kengi>");
  process.exit(2);
}
const LARGEST = 1024;
type Json = any;
const file = await Bun.file(input).arrayBuffer();
const head = new DataView(file);
if (head.getUint32(0, true) !== 0x46546c67) throw new Error("not a VRM file");
const jsonSize = head.getUint32(12, true);
const gltf: Json = JSON.parse(new TextDecoder().decode(new Uint8Array(file, 20, jsonSize)));
const bin = new Uint8Array(file, 28 + jsonSize);
const old: Json = gltf.extensions?.VRM,
  vrm: Json = gltf.extensions?.VRMC_vrm;
if (!old && !vrm) throw new Error("this file has no VRM part");
const outer: Json = (node: Json, name: string) => node?.extensions?.[name];

// ---- numbers from the file ----

const PARTS: Record<string, number> = { SCALAR: 1, VEC2: 2, VEC3: 3, VEC4: 4, MAT4: 16 };
function elements(
  view: number | undefined,
  offset: number,
  type: number,
  count: number,
  parts: number,
  stride = 0,
  normalized = false,
): number[] {
  const out = new Array<number>(count * parts).fill(0);
  if (view === undefined) return out;
  const v = gltf.bufferViews[view],
    d = new DataView(bin.buffer, bin.byteOffset + (v.byteOffset ?? 0) + offset);
  const [size, read, most] = (
    {
      5120: [1, (a: number) => d.getInt8(a), 127],
      5121: [1, (a: number) => d.getUint8(a), 255],
      5122: [2, (a: number) => d.getInt16(a, true), 32767],
      5123: [2, (a: number) => d.getUint16(a, true), 65535],
      5125: [4, (a: number) => d.getUint32(a, true), 1],
      5126: [4, (a: number) => d.getFloat32(a, true), 1],
    } as Record<number, [number, (a: number) => number, number]>
  )[type]!;
  const step = stride || v.byteStride || size * parts;
  for (let i = 0; i < count; i++) for (let k = 0; k < parts; k++) out[i * parts + k] = read(i * step + k * size) / (normalized ? most : 1);
  return out;
}
function accessor(index: number): number[] {
  const a = gltf.accessors[index],
    parts = PARTS[a.type]!;
  const out = elements(a.bufferView, a.byteOffset ?? 0, a.componentType, a.count, parts, 0, a.normalized);
  if (a.sparse) {
    const at = elements(a.sparse.indices.bufferView, a.sparse.indices.byteOffset ?? 0, a.sparse.indices.componentType, a.sparse.count, 1);
    const values = elements(
      a.sparse.values.bufferView,
      a.sparse.values.byteOffset ?? 0,
      a.componentType,
      a.sparse.count,
      parts,
      0,
      a.normalized,
    );
    at.forEach((to, i) => {
      for (let k = 0; k < parts; k++) out[to * parts + k] = values[i * parts + k]!;
    });
  }
  return out;
}

// ---- the skeleton, parents before children ----

const parentOf = new Map<number, number>();
gltf.nodes.forEach((n: Json, i: number) => n.children?.forEach((c: number) => parentOf.set(c, i)));
const order: number[] = [];
const visit = (n: number) => {
  order.push(n);
  gltf.nodes[n].children?.forEach(visit);
};
gltf.nodes.forEach((_: Json, i: number) => {
  if (!parentOf.has(i)) visit(i);
});
const placeOf = new Map(order.map((n, i) => [n, i]));
const at = (n: number | undefined) => (n === undefined || n < 0 ? -1 : (placeOf.get(n) ?? -1));

const HUMAN = (
  "hips spine chest upperChest neck head leftEye rightEye jaw leftUpperLeg leftLowerLeg leftFoot leftToes rightUpperLeg rightLowerLeg rightFoot rightToes " +
  "leftShoulder leftUpperArm leftLowerArm leftHand rightShoulder rightUpperArm rightLowerArm rightHand " +
  ["left", "right"]
    .flatMap(s =>
      [
        "ThumbMetacarpal",
        "ThumbProximal",
        "ThumbDistal",
        ...["Index", "Middle", "Ring", "Little"].flatMap(f => ["Proximal", "Intermediate", "Distal"].map(p => f + p)),
      ].map(b => s + b),
    )
    .join(" ")
).split(" ");
/** Version 0 counted the thumb one bone further out. */
const thumb = (name: string) =>
  name
    .replace("ThumbIntermediate", "ThumbProximal~")
    .replace(/ThumbProximal$/, "ThumbMetacarpal")
    .replace("~", "");
const humanNodes: Record<string, number> = old
  ? Object.fromEntries(old.humanoid.humanBones.map((b: Json) => [thumb(b.bone), b.node]))
  : Object.fromEntries(Object.entries<Json>(vrm.humanoid.humanBones).map(([name, b]) => [name, b.node]));
for (const need of ["hips", "spine", "head", "leftUpperLeg", "rightUpperLeg", "leftUpperArm", "rightUpperArm", "leftHand", "rightHand"])
  if (humanNodes[need] === undefined) throw new Error(`the ${need} bone is missing`);

const nodes = new Bytes();
for (const n of order) {
  const { translation = [0, 0, 0], rotation = [0, 0, 0, 1], scale = [1, 1, 1], matrix } = gltf.nodes[n];
  if (matrix) throw new Error("nodes with a matrix are not supported");
  nodes
    .f32(...translation)
    .i32(at(parentOf.get(n)))
    .f32(...rotation)
    .f32(...scale)
    .u32(0);
}
const human = new Bytes().i32(...HUMAN.map(name => at(humanNodes[name])));

// ---- pictures ----

const textures = new Bytes(),
  pixels = new Bytes();
const used = new Map<string, number>();
let textureCount = 0;
/** The number of a picture, or -1. Pictures nobody uses are left out. */
function texture(index: number | undefined, color: boolean): number {
  const source = index === undefined || index < 0 ? undefined : gltf.textures[index]?.source;
  if (source === undefined) return -1;
  const key = `${source}${color}`;
  if (used.has(key)) return used.get(key)!;
  const image = gltf.images[source],
    view = gltf.bufferViews[image.bufferView];
  if (image.mimeType !== "image/png") throw new Error(`pictures of type ${image.mimeType} are not supported yet`);
  let p = readPng(bin.subarray(view.byteOffset ?? 0, (view.byteOffset ?? 0) + view.byteLength));
  while (Math.max(p.width, p.height) > LARGEST) p = half(p);
  const first = pixels.size,
    { width, height } = p;
  let levels = 0;
  for (;;) {
    pixels.add(bc7(p));
    levels++;
    if (p.width <= 4 && p.height <= 4) break;
    p = half(p);
  }
  textures.u32(width, height, levels, first, pixels.size - first, color ? 1 : 0, 0, 0);
  used.set(key, textureCount);
  return textureCount++;
}

// ---- materials, all as MToon 1.0 ----

const linear = (c: number[] = [1, 1, 1, 1]) => c.map((v, i) => (i < 3 ? (v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4) : v));
const clamp = (v: number, a: number, b: number) => Math.max(a, Math.min(b, v));
/** Must match `Toon` in shaders/room.slang. */
const materials = new Bytes();
const modes: string[] = [];
const MODE = { OPAQUE: 0, MASK: 1, BLEND: 2 } as Record<string, number>;
gltf.materials.forEach((m: Json, i: number) => {
  const pbr = m.pbrMetallicRoughness ?? {},
    toon = outer(m, "VRMC_materials_mtoon"),
    was = old?.materialProperties?.[i],
    mtoon0 = was?.shader === "VRM/MToon";
  const t = {
    base: (pbr.baseColorFactor ?? [1, 1, 1, 1]) as number[],
    shade: [1, 1, 1],
    emissive: ((m.emissiveFactor ?? [0, 0, 0]) as number[]).map(
      v => v * (outer(m, "KHR_materials_emissive_strength")?.emissiveStrength ?? 1),
    ),
    rim: [0, 0, 0],
    matcapColor: [0, 0, 0],
    outline: [0, 0, 0],
    shift: 0,
    toony: 0.9,
    even: 0.9,
    rimPower: 5,
    rimLift: 0,
    rimMix: 1,
    outlineWidth: 0,
    outlineMix: 1,
    outlineMode: 0,
    cutoff: m.alphaMode === "MASK" ? (m.alphaCutoff ?? 0.5) : 0,
    bump: m.normalTexture?.scale ?? 1,
    scroll: [0, 0, 0],
    shiftScale: 1,
    baseMap: texture(pbr.baseColorTexture?.index, true),
    shadeMap: -1,
    normalMap: texture(m.normalTexture?.index, false),
    emissiveMap: texture(m.emissiveTexture?.index, true),
    matcapMap: -1,
    rimMap: -1,
    shiftMap: -1,
    widthMap: -1,
    scrollMap: -1,
    mode: MODE[m.alphaMode ?? "OPAQUE"]!,
    both: !!m.doubleSided,
    writes: m.alphaMode !== "BLEND",
    queue: 0,
    uv: [0, 0, 1, 1],
    toon: true,
  };
  const area = outer(pbr.baseColorTexture, "KHR_texture_transform");
  if (area) t.uv = [...(area.offset ?? [0, 0]), ...(area.scale ?? [1, 1])];
  if (toon) {
    Object.assign(t, {
      shade: toon.shadeColorFactor ?? [1, 1, 1],
      shift: toon.shadingShiftFactor ?? 0,
      toony: toon.shadingToonyFactor ?? 0.9,
      even: toon.giEqualizationFactor ?? 0.9,
      rim: toon.parametricRimColorFactor ?? [0, 0, 0],
      rimPower: toon.parametricRimFresnelPowerFactor ?? 5,
      rimLift: toon.parametricRimLiftFactor ?? 0,
      rimMix: toon.rimLightingMixFactor ?? 1,
      matcapColor: toon.matcapFactor ?? [1, 1, 1],
      outline: toon.outlineColorFactor ?? [0, 0, 0],
      outlineMix: toon.outlineLightingMixFactor ?? 1,
      outlineMode: { none: 0, worldCoordinates: 1, screenCoordinates: 2 }[toon.outlineWidthMode as string] ?? 0,
      outlineWidth: toon.outlineWidthFactor ?? 0,
      shadeMap: texture(toon.shadeMultiplyTexture?.index, true),
      matcapMap: texture(toon.matcapTexture?.index, true),
      rimMap: texture(toon.rimMultiplyTexture?.index, true),
      shiftMap: texture(toon.shadingShiftTexture?.index, false),
      shiftScale: toon.shadingShiftTexture?.scale ?? 1,
      widthMap: texture(toon.outlineWidthMultiplyTexture?.index, false),
      scrollMap: texture(toon.uvAnimationMaskTexture?.index, false),
      scroll: [toon.uvAnimationScrollXSpeedFactor ?? 0, toon.uvAnimationScrollYSpeedFactor ?? 0, toon.uvAnimationRotationSpeedFactor ?? 0],
      writes: t.writes || !!toon.transparentWithZWrite,
      queue: toon.renderQueueOffsetNumber ?? 0,
    });
    if (t.matcapMap < 0) t.matcapColor = [0, 0, 0];
  } else if (mtoon0) {
    const f = was.floatProperties,
      v = was.vectorProperties,
      tex = was.textureProperties,
      low = f._ShadeShift ?? 0,
      high = 1 + (low - 1) * (f._ShadeToony ?? 0.9),
      blend = f._BlendMode ?? 0;
    Object.assign(t, {
      base: linear(v._Color),
      shade: linear(v._ShadeColor),
      emissive: (v._EmissionColor ?? [0, 0, 0]).slice(0, 3),
      shift: clamp(-(low + high) / 2, -1, 1),
      toony: clamp((2 - (high - low)) / 2, 0, 1),
      even: clamp(1 - (f._IndirectLightIntensity ?? 0.1), 0, 1),
      rim: linear(v._RimColor ?? [0, 0, 0, 1]),
      rimPower: f._RimFresnelPower ?? 1,
      rimLift: f._RimLift ?? 0,
      rimMix: f._RimLightingMix ?? 0,
      matcapColor: tex._SphereAdd === undefined ? [0, 0, 0] : [1, 1, 1],
      outline: linear(v._OutlineColor),
      outlineMix: f._OutlineColorMode ? (f._OutlineLightingMix ?? 1) : 0,
      outlineMode: f._OutlineWidthMode ?? 0,
      outlineWidth: (f._OutlineWidth ?? 0) * ((f._OutlineWidthMode ?? 0) === 2 ? 0.005 : 0.01),
      baseMap: texture(tex._MainTex, true),
      shadeMap: texture(tex._ShadeTexture, true),
      normalMap: texture(tex._BumpMap, false),
      bump: f._BumpScale ?? 1,
      emissiveMap: texture(tex._EmissionMap, true),
      matcapMap: texture(tex._SphereAdd, true),
      rimMap: texture(tex._RimTexture, true),
      widthMap: texture(tex._OutlineWidthTexture, false),
      scrollMap: texture(tex._UvAnimMaskTexture, false),
      scroll: [f._UvAnimScrollX ?? 0, -(f._UvAnimScrollY ?? 0), (f._UvAnimRotation ?? 0) * 2 * Math.PI],
      cutoff: blend === 1 ? (f._Cutoff ?? 0.5) : 0,
      mode: blend === 0 ? 0 : blend === 1 ? 1 : 2,
      writes: blend !== 2,
      both: (f._CullMode ?? 2) === 0,
      queue: (was.renderQueue ?? 3000) - 3000,
    });
    const [ox, oy, sx, sy] = v._MainTex ?? [0, 0, 1, 1];
    t.uv = [ox, 1 - oy - sy, sx, sy];
  } else t.toon = !!outer(m, "KHR_materials_unlit") ? ((t.shade = t.base.slice(0, 3)), true) : false;
  modes.push(["solid", "cut out", "clear"][t.mode]!);
  materials
    .f32(...t.base)
    .f32(...t.shade.slice(0, 3), t.shift)
    .f32(...t.emissive.slice(0, 3), t.toony)
    .f32(...t.rim.slice(0, 3), t.rimPower)
    .f32(...t.matcapColor, t.rimLift)
    .f32(...t.outline.slice(0, 3), t.outlineWidth);
  materials
    .f32(t.rimMix, t.outlineMix, t.even, t.cutoff)
    .f32(...t.scroll, t.bump)
    .f32(...t.uv);
  materials
    .i32(t.baseMap, t.shadeMap, t.normalMap, t.emissiveMap, t.matcapMap, t.rimMap, t.shiftMap, t.widthMap, t.scrollMap)
    .f32(t.shiftScale)
    .u32(t.mode | (t.both ? 4 : 0) | (t.writes ? 8 : 0) | (t.toon ? 16 : 0) | (t.outlineMode << 5))
    .i32(t.queue);
});

// ---- the body ----

const vertices = new Bytes(),
  indices = new Bytes(),
  parts = new Bytes(),
  joints = new Bytes();
let vertexCount = 0,
  indexCount = 0,
  partCount = 0,
  jointCount = 0;
const skinStart = new Map<number, number>();
/** Where the points of each mesh went, so expressions can find them. */
const meshAt = new Map<number, { first: number; count: number; targets: Json[] }[]>();
/** 0 is always drawn, 1 only for others, 2 only for the player itself, 3 lets the engine hide the head. */
const VIEW: Record<string, number> = { both: 0, thirdpersononly: 1, firstpersononly: 2, auto: 3 };
function viewOf(node: number, mesh: number): number {
  const a = old
    ? old.firstPerson?.meshAnnotations?.find((x: Json) => x.mesh === mesh)?.firstPersonFlag
    : vrm.firstPerson?.meshAnnotations?.find((x: Json) => x.node === node)?.type;
  return VIEW[String(a ?? "auto").toLowerCase()] ?? 3;
}
for (const n of order) {
  const { mesh, skin } = gltf.nodes[n];
  if (mesh === undefined) continue;
  let start: number;
  if (skin === undefined) {
    start = jointCount++;
    joints.i32(at(n), 0, 0, 0).f32(1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1);
  } else if (skinStart.has(skin)) start = skinStart.get(skin)!;
  else {
    skinStart.set(skin, (start = jointCount));
    const s = gltf.skins[skin],
      inverse = accessor(s.inverseBindMatrices);
    if (s.joints.length > 256) throw new Error("a skin has more than 256 bones");
    s.joints.forEach((j: number, i: number) => joints.i32(at(j), 0, 0, 0).f32(...inverse.slice(i * 16, i * 16 + 16)));
    jointCount += s.joints.length;
  }
  const pieces: { first: number; count: number; targets: Json[] }[] = [];
  const placed = new Map<number, number>();
  for (const p of gltf.meshes[mesh].primitives) {
    if ((p.mode ?? 4) !== 4) throw new Error("only triangles are supported");
    let first = placed.get(p.attributes.POSITION);
    if (first === undefined) {
      first = vertexCount;
      placed.set(p.attributes.POSITION, first);
      const [pos, normal, uv, joint, weight] = ["POSITION", "NORMAL", "TEXCOORD_0", "JOINTS_0", "WEIGHTS_0"].map(k =>
        p.attributes[k] === undefined ? undefined : accessor(p.attributes[k]),
      );
      const count = pos!.length / 3;
      for (let i = 0; i < count; i++) {
        // Weights are stored in 255 steps that always add up.
        const w = weight ? weight.slice(i * 4, i * 4 + 4) : [1, 0, 0, 0],
          sum = w.reduce((a, b) => a + b, 0) || 1,
          whole = w.map(x => Math.round((x / sum) * 255));
        whole[whole.indexOf(Math.max(...whole))]! += 255 - whole.reduce((a, b) => a + b, 0);
        putVertex(vertices, {
          position: pos!.slice(i * 3, i * 3 + 3) as V3,
          normal: (normal?.slice(i * 3, i * 3 + 3) ?? [0, 1, 0]) as V3,
          uv: (uv?.slice(i * 2, i * 2 + 2) ?? [0, 0]) as [number, number],
          joints: joint?.slice(i * 4, i * 4 + 4),
          weights: whole,
        });
      }
      vertexCount += count;
      pieces.push({ first, count, targets: p.targets ?? [] });
    }
    const list =
      p.indices === undefined ? Array.from({ length: gltf.accessors[p.attributes.POSITION].count }, (_, i) => i) : accessor(p.indices);
    for (const i of list) indices.u32(first + i);
    parts.u32(indexCount, list.length, p.material ?? 0, start).u32(viewOf(n, mesh), 0, 0, 0);
    indexCount += list.length;
    partCount++;
  }
  meshAt.set(mesh, pieces);
}

// ---- expressions: each one is a list of points that move ----

const EXPRESSIONS =
  "happy angry sad relaxed surprised aa ih ou ee oh blink blinkLeft blinkRight lookUp lookDown lookLeft lookRight neutral".split(" ");
const FROM_OLD: Record<string, string> = {
  joy: "happy",
  fun: "relaxed",
  sorrow: "sad",
  a: "aa",
  i: "ih",
  u: "ou",
  e: "ee",
  o: "oh",
  blink_l: "blinkLeft",
  blink_r: "blinkRight",
  lookup: "lookUp",
  lookdown: "lookDown",
  lookleft: "lookLeft",
  lookright: "lookRight",
};
interface Face {
  name: string;
  moves: { mesh: number; index: number; weight: number }[];
  colors: Json[];
  shifts: Json[];
  binary: boolean;
  blocks: number[];
}
const BLOCK: Record<string, number> = { none: 0, block: 1, blend: 2 };
const faces: Face[] = old
  ? old.blendShapeMaster.blendShapeGroups.map((g: Json) => ({
      name:
        FROM_OLD[g.presetName] ??
        (EXPRESSIONS.includes(g.presetName)
          ? g.presetName
          : (EXPRESSIONS.find(e => e.toLowerCase() === String(g.name).toLowerCase()) ?? g.name)),
      moves: (g.binds ?? []).map((b: Json) => ({ ...b, weight: b.weight / 100 })),
      colors: [],
      shifts: [],
      binary: !!g.isBinary,
      blocks: [0, 0, 0],
    }))
  : ["preset", "custom"].flatMap(set =>
      Object.entries<Json>(vrm.expressions?.[set] ?? {}).map(([name, e]) => ({
        name,
        moves: (e.morphTargetBinds ?? []).map((b: Json) => ({ mesh: gltf.nodes[b.node].mesh, index: b.index, weight: b.weight })),
        colors: e.materialColorBinds ?? [],
        shifts: e.textureTransformBinds ?? [],
        binary: !!e.isBinary,
        blocks: [e.overrideBlink, e.overrideLookAt, e.overrideMouth].map(b => BLOCK[b ?? "none"]!),
      })),
    );
const faceList = new Bytes(),
  moves = new Bytes(),
  changes = new Bytes();
let moveCount = 0,
  changeCount = 0;
const cached = new Map<string, number[]>();
const read = (i: number) => {
  const k = String(i);
  if (!cached.has(k)) cached.set(k, accessor(i));
  return cached.get(k)!;
};
const COLOR = ["color", "emissionColor", "shadeColor", "matcapColor", "rimColor", "outlineColor"];
for (const f of faces) {
  const sum = new Map<number, number[]>();
  for (const m of f.moves)
    for (const piece of meshAt.get(m.mesh) ?? []) {
      const target = piece.targets[m.index];
      if (!target) continue;
      const p = read(target.POSITION),
        n = target.NORMAL === undefined ? undefined : read(target.NORMAL);
      for (let i = 0; i < piece.count; i++) {
        const v = [p[i * 3]!, p[i * 3 + 1]!, p[i * 3 + 2]!, n?.[i * 3] ?? 0, n?.[i * 3 + 1] ?? 0, n?.[i * 3 + 2] ?? 0];
        if (Math.max(Math.abs(v[0]!), Math.abs(v[1]!), Math.abs(v[2]!)) < 1e-6) continue;
        const s = sum.get(piece.first + i) ?? [0, 0, 0, 0, 0, 0];
        sum.set(
          piece.first + i,
          s.map((x, k) => x + v[k]! * m.weight),
        );
      }
    }
  const first = moveCount,
    firstChange = changeCount;
  for (const [i, v] of [...sum].sort((a, b) => a[0] - b[0])) {
    moves
      .f32(...v.slice(0, 3))
      .u32(i)
      .f32(...v.slice(3))
      .u32(0);
    moveCount++;
  }
  for (const c of f.colors) {
    changes.u32(c.material, COLOR.indexOf(c.type), 0, 0).f32(...c.targetValue);
    changeCount++;
  }
  for (const c of f.shifts) {
    changes.u32(c.material, 6, 0, 0).f32(...(c.offset ?? [0, 0]), ...(c.scale ?? [1, 1]));
    changeCount++;
  }
  faceList
    .i32(EXPRESSIONS.indexOf(f.name))
    .u32(
      first,
      moveCount - first,
      firstChange,
      changeCount - firstChange,
      f.binary ? 1 : 0,
      f.blocks[0]! | (f.blocks[1]! << 2) | (f.blocks[2]! << 4),
      0,
    );
}

// ---- hair and clothes that swing ----

const colliders = new Bytes(),
  springs = new Bytes(),
  swings = new Bytes();
let colliderCount = 0,
  swingCount = 0,
  springCount = 0;
const groupOf: [number, number][] = [];
const groupList = new Bytes();
function collider(node: number, a: number[], b: number[], radius: number) {
  colliders
    .f32(...a, radius)
    .f32(...b)
    .i32(at(node));
  return colliderCount++;
}
interface Joint {
  node: number;
  stiffness: number;
  gravity: number;
  dir: number[];
  drag: number;
  radius: number;
}
/** Every spring is a chain of joints. The last one has nothing after it and only marks the end. */
function spring(chain: Joint[], center: number, groups: number[]) {
  const first = groupList.size / 4;
  for (const g of groups) for (let i = groupOf[g]![0]; i < groupOf[g]![1]; i++) groupList.u32(i);
  springs
    .u32(swingCount, chain.length)
    .i32(at(center))
    .u32(first, groupList.size / 4 - first, 0, 0, 0);
  for (const j of chain)
    swings
      .i32(at(j.node))
      .f32(j.stiffness, j.gravity, j.drag)
      .f32(...j.dir, j.radius);
  swingCount += chain.length;
  springCount++;
}
if (old) {
  const s = old.secondaryAnimation ?? {};
  // Version 0 kept these with z the other way round.
  for (const g of s.colliderGroups ?? []) {
    const first = colliderCount;
    for (const c of g.colliders) {
      const p = [c.offset.x, c.offset.y, -c.offset.z];
      collider(g.node, p, p, c.radius);
    }
    groupOf.push([first, colliderCount]);
  }
  for (const g of s.boneGroups ?? []) {
    const joint = (node: number): Joint => ({
      node,
      stiffness: g.stiffiness,
      gravity: g.gravityPower,
      dir: [g.gravityDir.x, g.gravityDir.y, g.gravityDir.z],
      drag: g.dragForce,
      radius: g.hitRadius,
    });
    // One bone may branch. Each branch becomes a chain, and only the first of them moves what they share.
    const follow = (n: number, before: Joint[]) => {
      const kids = gltf.nodes[n].children ?? [],
        chain = [...before, joint(n)];
      if (!kids.length) return spring(chain, g.center, g.colliderGroups ?? []);
      follow(kids[0], chain);
      for (const k of kids.slice(1)) follow(k, []);
    };
    for (const b of g.bones) follow(b, []);
  }
} else {
  const s = gltf.extensions.VRMC_springBone ?? {},
    all: Json[] = s.colliders ?? [];
  for (const g of s.colliderGroups ?? []) {
    const first = colliderCount;
    for (const i of g.colliders) {
      const c = all[i],
        shape = c.shape.sphere ?? c.shape.capsule;
      collider(c.node, shape.offset ?? [0, 0, 0], shape.tail ?? shape.offset ?? [0, 0, 0], shape.radius ?? 0);
    }
    groupOf.push([first, colliderCount]);
  }
  for (const x of s.springs ?? [])
    spring(
      x.joints.map((j: Json) => ({
        node: j.node,
        stiffness: j.stiffness ?? 1,
        gravity: j.gravityPower ?? 0,
        dir: j.gravityDir ?? [0, -1, 0],
        drag: j.dragForce ?? 0.5,
        radius: j.hitRadius ?? 0,
      })),
      x.center ?? -1,
      x.colliderGroups ?? [],
    );
}

// ---- bones that follow other bones ----

const constraints = new Bytes();
let constraintCount = 0;
const AXES = ["X", "Y", "Z"],
  AIMS = ["PositiveX", "NegativeX", "PositiveY", "NegativeY", "PositiveZ", "NegativeZ"];
for (const n of order) {
  const c = outer(gltf.nodes[n], "VRMC_node_constraint")?.constraint;
  if (!c) continue;
  const [kind, x] = c.roll ? [0, c.roll] : c.aim ? [1, c.aim] : [2, c.rotation];
  constraints
    .u32(kind)
    .i32(at(n), at(x.source))
    .u32(kind === 0 ? AXES.indexOf(x.rollAxis) : kind === 1 ? AIMS.indexOf(x.aimAxis) : 0)
    .f32(x.weight ?? 1, 0, 0, 0);
  constraintCount++;
}

// ---- where the eyes go, who made it, and which way it faces ----

const look0 = old?.firstPerson,
  look1 = vrm?.lookAt;
const range = (r: Json, isOld: boolean): number[] =>
  r ? (isOld ? [r.xRange ?? 90, r.yRange ?? 10] : [r.inputMaxValue ?? 90, r.outputScale ?? 10]) : [90, 10];
const ranges = old
  ? [look0?.lookAtHorizontalInner, look0?.lookAtHorizontalOuter, look0?.lookAtVerticalDown, look0?.lookAtVerticalUp].flatMap(r =>
      range(r, true),
    )
  : [look1?.rangeMapHorizontalInner, look1?.rangeMapHorizontalOuter, look1?.rangeMapVerticalDown, look1?.rangeMapVerticalUp].flatMap(r =>
      range(r, false),
    );
const eyes = old
  ? (o => [o?.x ?? 0, o?.y ?? 0.06, -(o?.z ?? 0)])(look0?.firstPersonBoneOffset)
  : (look1?.offsetFromHeadBone ?? [0, 0.06, 0]);
const byBone = old ? look0?.lookAtTypeName !== "BlendShape" : (look1?.type ?? "bone") === "bone";
const meta = old?.meta ?? vrm.meta;
const info = {
  version: old ? "0" : "1",
  name: meta.title ?? meta.name ?? "",
  authors: meta.authors ?? [meta.author ?? ""],
  licence: meta.licenseName ?? meta.licenseUrl ?? "",
  user: meta.allowedUserName ?? meta.avatarPermission ?? "",
};
/** Version 1 models look along +z, version 0 ones along -z like the engine. */
const model = new Bytes()
  .u32(old ? 0 : 1, byBone ? 1 : 0, EXPRESSIONS.length, 0)
  .f32(...eyes, 0)
  .f32(...ranges);

const size = await writePack(output, {
  model,
  nodes,
  human,
  vertices,
  indices,
  parts,
  joints,
  toon: materials,
  textures,
  pixels,
  faces: faceList,
  moves,
  changes,
  bumpers: colliders,
  groups: groupList,
  springs,
  swings,
  holds: constraints,
  about: new Bytes().add(new TextEncoder().encode(JSON.stringify(info))),
});
console.log(
  `${output}: VRM ${info.version}, "${info.name}" by ${info.authors.join(", ")}, licence ${info.licence}, may be used by ${info.user}`,
);
console.log(
  `  ${vertexCount} points, ${indexCount / 3} triangles in ${partCount} parts, ${order.length} bones, ${jointCount} joints, ${textureCount} pictures, ${gltf.materials.length} materials (${[...new Set(modes)].join(", ")})`,
);
console.log(
  `  ${faces.length} expressions moving ${moveCount} points, ${springCount} springs with ${swingCount} joints, ${colliderCount} colliders, ${constraintCount} constraints, ${(size / 1e6).toFixed(1)} MB`,
);
