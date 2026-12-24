#!/usr/bin/env bun
// Turns a VRM character, version 0.x or 1.0, into a .kengi model:  bun convert/vrm.ts <in.vrm> <out.kengi>
// Both versions come out the same: facing -z, with MToon 1.0 materials, springs, constraints, expressions and look-at.
import { namesOf } from "../engine/scene/authoring/layout.ts";
import { corner, Pack, type V3 } from "../engine/scene/authoring/pack.ts";
import { readPng } from "./png.ts";
import { bc7, half } from "./texture.ts";

const [input, output] = process.argv.slice(2);
if (!input || !output) {
  console.error("bun convert/vrm.ts <in.vrm> <out.kengi>");
  process.exit(2);
}
const LARGEST = 1024;
const pack = new Pack("Character");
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

for (const n of order) {
  const { translation = [0, 0, 0], rotation = [0, 0, 0, 1], scale = [1, 1, 1], matrix } = gltf.nodes[n];
  if (matrix) throw new Error("nodes with a matrix are not supported");
  pack.add("nodes", { position: translation, parent: at(parentOf.get(n)), rotation, scale });
}
for (const bone of namesOf("characters/parts.zig", "Bone").keys()) pack.add("human", at(humanNodes[bone]));

// ---- pictures ----

const used = new Map<string, number>();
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
  const first = pack.count("pixels"),
    { width, height } = p;
  let levels = 0;
  for (;;) {
    pack.bytes("pixels", bc7(p));
    levels++;
    if (p.width <= 4 && p.height <= 4) break;
    p = half(p);
  }
  const number = pack.add("textures", { width, height, levels, first, size: pack.count("pixels") - first, color: color ? 1 : 0 });
  used.set(key, number);
  return number;
}

// ---- materials, all as MToon 1.0 ----

const linear = (c: number[] = [1, 1, 1, 1]) => c.map((v, i) => (i < 3 ? (v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4) : v));
const clamp = (v: number, a: number, b: number) => Math.max(a, Math.min(b, v));
const modes: string[] = [];
/** How see-through a material is, by the names `Toon.Mode` has for it. */
const SEE = { OPAQUE: "solid", MASK: "cut_out", BLEND: "clear" } as Record<string, string>;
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
    matcap: [0, 0, 0],
    outline: [0, 0, 0],
    shift: 0,
    toony: 0.9,
    even: 0.9,
    rim_power: 5,
    rim_lift: 0,
    rim_mix: 1,
    outline_width: 0,
    outline_mix: 1,
    line: 0,
    cutoff: m.alphaMode === "MASK" ? (m.alphaCutoff ?? 0.5) : 0,
    bump: m.normalTexture?.scale ?? 1,
    scroll: [0, 0, 0],
    shift_scale: 1,
    base_map: texture(pbr.baseColorTexture?.index, true),
    shade_map: -1,
    normal_map: texture(m.normalTexture?.index, false),
    emissive_map: texture(m.emissiveTexture?.index, true),
    matcap_map: -1,
    rim_map: -1,
    shift_map: -1,
    width_map: -1,
    scroll_map: -1,
    see: SEE[m.alphaMode ?? "OPAQUE"]!,
    both_sides: !!m.doubleSided,
    writes_depth: m.alphaMode !== "BLEND",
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
      rim_power: toon.parametricRimFresnelPowerFactor ?? 5,
      rim_lift: toon.parametricRimLiftFactor ?? 0,
      rim_mix: toon.rimLightingMixFactor ?? 1,
      matcap: toon.matcapFactor ?? [1, 1, 1],
      outline: toon.outlineColorFactor ?? [0, 0, 0],
      outline_mix: toon.outlineLightingMixFactor ?? 1,
      line: { none: 0, worldCoordinates: 1, screenCoordinates: 2 }[toon.outlineWidthMode as string] ?? 0,
      outline_width: toon.outlineWidthFactor ?? 0,
      shade_map: texture(toon.shadeMultiplyTexture?.index, true),
      matcap_map: texture(toon.matcapTexture?.index, true),
      rim_map: texture(toon.rimMultiplyTexture?.index, true),
      shift_map: texture(toon.shadingShiftTexture?.index, false),
      shift_scale: toon.shadingShiftTexture?.scale ?? 1,
      width_map: texture(toon.outlineWidthMultiplyTexture?.index, false),
      scroll_map: texture(toon.uvAnimationMaskTexture?.index, false),
      scroll: [toon.uvAnimationScrollXSpeedFactor ?? 0, toon.uvAnimationScrollYSpeedFactor ?? 0, toon.uvAnimationRotationSpeedFactor ?? 0],
      writes_depth: t.writes_depth || !!toon.transparentWithZWrite,
      queue: toon.renderQueueOffsetNumber ?? 0,
    });
    if (t.matcap_map < 0) t.matcap = [0, 0, 0];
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
      rim_power: f._RimFresnelPower ?? 1,
      rim_lift: f._RimLift ?? 0,
      rim_mix: f._RimLightingMix ?? 0,
      matcap: tex._SphereAdd === undefined ? [0, 0, 0] : [1, 1, 1],
      outline: linear(v._OutlineColor),
      outline_mix: f._OutlineColorMode ? (f._OutlineLightingMix ?? 1) : 0,
      line: f._OutlineWidthMode ?? 0,
      outline_width: (f._OutlineWidth ?? 0) * ((f._OutlineWidthMode ?? 0) === 2 ? 0.005 : 0.01),
      base_map: texture(tex._MainTex, true),
      shade_map: texture(tex._ShadeTexture, true),
      normal_map: texture(tex._BumpMap, false),
      bump: f._BumpScale ?? 1,
      emissive_map: texture(tex._EmissionMap, true),
      matcap_map: texture(tex._SphereAdd, true),
      rim_map: texture(tex._RimTexture, true),
      width_map: texture(tex._OutlineWidthTexture, false),
      scroll_map: texture(tex._UvAnimMaskTexture, false),
      scroll: [f._UvAnimScrollX ?? 0, -(f._UvAnimScrollY ?? 0), (f._UvAnimRotation ?? 0) * 2 * Math.PI],
      cutoff: blend === 1 ? (f._Cutoff ?? 0.5) : 0,
      see: blend === 0 ? "solid" : blend === 1 ? "cut_out" : "clear",
      writes_depth: blend !== 2,
      both_sides: (f._CullMode ?? 2) === 0,
      queue: (was.renderQueue ?? 3000) - 3000,
    });
    const [ox, oy, sx, sy] = v._MainTex ?? [0, 0, 1, 1];
    t.uv = [ox, 1 - oy - sy, sx, sy];
  } else t.toon = !!outer(m, "KHR_materials_unlit") ? ((t.shade = t.base.slice(0, 3)), true) : false;
  modes.push(t.see);
  const { see, both_sides, writes_depth, toon: shaded, line, ...rest } = t;
  const three = (v: number[]) => v.slice(0, 3);
  pack.add("toon", {
    ...rest,
    shade: three(t.shade),
    emissive: three(t.emissive),
    rim: three(t.rim),
    outline: three(t.outline),
    mode: { see, both_sides, writes_depth, toon: shaded, line },
  });
});

// ---- the body ----

const skinStart = new Map<number, number>();
/** Where the points of each mesh went, so expressions can find them. */
const meshAt = new Map<number, { first: number; count: number; targets: Json[] }[]>();
/** Who sees a part, by the names `BodyPart.view` has for it. */
const VIEW: Record<string, string> = { both: "always", thirdpersononly: "only_others", firstpersononly: "only_self", auto: "without_head" };
function viewOf(node: number, mesh: number): string {
  const a = old
    ? old.firstPerson?.meshAnnotations?.find((x: Json) => x.mesh === mesh)?.firstPersonFlag
    : vrm.firstPerson?.meshAnnotations?.find((x: Json) => x.node === node)?.type;
  return VIEW[String(a ?? "auto").toLowerCase()] ?? "without_head";
}
for (const n of order) {
  const { mesh, skin } = gltf.nodes[n];
  if (mesh === undefined) continue;
  let start: number;
  if (skin === undefined) {
    start = pack.add("joints", { node: at(n), inverse: [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1] });
  } else if (skinStart.has(skin)) start = skinStart.get(skin)!;
  else {
    skinStart.set(skin, (start = pack.count("joints")));
    const s = gltf.skins[skin],
      inverse = accessor(s.inverseBindMatrices);
    if (s.joints.length > 256) throw new Error("a skin has more than 256 bones");
    s.joints.forEach((j: number, i: number) => pack.add("joints", { node: at(j), inverse: inverse.slice(i * 16, i * 16 + 16) }));
  }
  const pieces: { first: number; count: number; targets: Json[] }[] = [];
  const placed = new Map<number, number>();
  for (const p of gltf.meshes[mesh].primitives) {
    if ((p.mode ?? 4) !== 4) throw new Error("only triangles are supported");
    let first = placed.get(p.attributes.POSITION);
    if (first === undefined) {
      first = pack.count("vertices");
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
        const three = (list: number[] | undefined, other: V3) => (list?.slice(i * 3, i * 3 + 3) ?? other) as V3;
        pack.add("vertices", {
          ...corner(three(pos, [0, 0, 0]), three(normal, [0, 1, 0]), (uv?.slice(i * 2, i * 2 + 2) ?? [0, 0]) as [number, number]),
          joints: joint?.slice(i * 4, i * 4 + 4) ?? [0, 0, 0, 0],
          weights: whole,
        });
      }
      pieces.push({ first, count, targets: p.targets ?? [] });
    }
    const list =
      p.indices === undefined ? Array.from({ length: gltf.accessors[p.attributes.POSITION].count }, (_, i) => i) : accessor(p.indices);
    const part = { first: pack.count("indices"), count: list.length, material: p.material ?? 0, joints: start, view: viewOf(n, mesh) };
    pack.add("parts", part);
    for (const i of list) pack.add("indices", first + i);
  }
  meshAt.set(mesh, pieces);
}

// ---- expressions: each one is a list of points that move ----

const EXPRESSIONS = [...namesOf("characters/parts.zig", "Expression").keys()];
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
const cached = new Map<string, number[]>();
const read = (i: number) => {
  const k = String(i);
  if (!cached.has(k)) cached.set(k, accessor(i));
  return cached.get(k)!;
};
/** What an expression can change, by the names `Change.kind` has for it. */
const COLOR: Record<string, string> = {
  color: "base",
  emissionColor: "emissive",
  shadeColor: "shade",
  matcapColor: "matcap",
  rimColor: "rim",
  outlineColor: "outline",
};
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
  const first = pack.count("moves"),
    first_change = pack.count("changes");
  for (const [vertex, v] of [...sum].sort((a, b) => a[0] - b[0]))
    pack.add("moves", { position: v.slice(0, 3), vertex, normal: v.slice(3) });
  for (const c of f.colors) pack.add("changes", { material: c.material, kind: COLOR[c.type]!, to: c.targetValue });
  for (const c of f.shifts)
    pack.add("changes", { material: c.material, kind: "uv", to: [...(c.offset ?? [0, 0]), ...(c.scale ?? [1, 1])] });
  pack.add("faces", {
    name: EXPRESSIONS.indexOf(f.name),
    first,
    count: pack.count("moves") - first,
    first_change,
    changes: pack.count("changes") - first_change,
    binary: f.binary ? 1 : 0,
    blocks: f.blocks[0]! | (f.blocks[1]! << 2) | (f.blocks[2]! << 4),
  });
}

// ---- hair and clothes that swing ----

/** Where the colliders of each group are. */
const groupOf: [number, number][] = [];
function collider(node: number, a: number[], b: number[], radius: number) {
  pack.add("bumpers", { a, radius, b, node: at(node) });
}
interface Joint {
  node: number;
  stiffness: number;
  gravity: number;
  direction: number[];
  drag: number;
  radius: number;
}
/** Every spring is a chain of joints. The last one has nothing after it and only marks the end. */
function spring(chain: Joint[], center: number, groups: number[]) {
  const first_bumper = pack.count("groups");
  for (const g of groups) for (let i = groupOf[g]![0]; i < groupOf[g]![1]; i++) pack.add("groups", i);
  pack.add("springs", {
    first: pack.count("swings"),
    count: chain.length,
    center: at(center),
    first_bumper,
    bumpers: pack.count("groups") - first_bumper,
  });
  for (const j of chain) pack.add("swings", { ...j, node: at(j.node) });
}
if (old) {
  const s = old.secondaryAnimation ?? {};
  // Version 0 kept these with z the other way round.
  for (const g of s.colliderGroups ?? []) {
    const first = pack.count("bumpers");
    for (const c of g.colliders) {
      const p = [c.offset.x, c.offset.y, -c.offset.z];
      collider(g.node, p, p, c.radius);
    }
    groupOf.push([first, pack.count("bumpers")]);
  }
  for (const g of s.boneGroups ?? []) {
    const joint = (node: number): Joint => ({
      node,
      stiffness: g.stiffiness,
      gravity: g.gravityPower,
      direction: [g.gravityDir.x, g.gravityDir.y, g.gravityDir.z],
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
    const first = pack.count("bumpers");
    for (const i of g.colliders) {
      const c = all[i],
        shape = c.shape.sphere ?? c.shape.capsule;
      collider(c.node, shape.offset ?? [0, 0, 0], shape.tail ?? shape.offset ?? [0, 0, 0], shape.radius ?? 0);
    }
    groupOf.push([first, pack.count("bumpers")]);
  }
  for (const x of s.springs ?? [])
    spring(
      x.joints.map((j: Json) => ({
        node: j.node,
        stiffness: j.stiffness ?? 1,
        gravity: j.gravityPower ?? 0,
        direction: j.gravityDir ?? [0, -1, 0],
        drag: j.dragForce ?? 0.5,
        radius: j.hitRadius ?? 0,
      })),
      x.center ?? -1,
      x.colliderGroups ?? [],
    );
}

// ---- bones that follow other bones ----

const AXES = ["X", "Y", "Z"],
  AIMS = ["PositiveX", "NegativeX", "PositiveY", "NegativeY", "PositiveZ", "NegativeZ"];
for (const n of order) {
  const c = outer(gltf.nodes[n], "VRMC_node_constraint")?.constraint;
  if (!c) continue;
  const [kind, x] = c.roll ? ["roll", c.roll] : c.aim ? ["aim", c.aim] : ["copy", c.rotation];
  pack.add("holds", {
    kind,
    node: at(n),
    source: at(x.source),
    axis: kind === "roll" ? AXES.indexOf(x.rollAxis) : kind === "aim" ? AIMS.indexOf(x.aimAxis) : 0,
    weight: x.weight ?? 1,
  });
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
pack.add("model", {
  // Version 1 models look along +z, version 0 ones along -z like the engine.
  backwards: old ? 0 : 1,
  eyes_by_bone: byBone ? 1 : 0,
  expressions: EXPRESSIONS.length,
  eyes: [...eyes, 0],
  ranges,
});
pack.extra("about", new TextEncoder().encode(JSON.stringify(info)));

const size = await pack.write(output);
const n = (section: string) => pack.count(section);
console.log(
  `${output}: VRM ${info.version}, "${info.name}" by ${info.authors.join(", ")}, licence ${info.licence}, may be used by ${info.user}`,
);
console.log(
  `  ${n("vertices")} points, ${n("indices") / 3} triangles in ${n("parts")} parts, ${order.length} bones, ${n("joints")} joints, ${n("textures")} pictures, ${gltf.materials.length} materials (${[...new Set(modes)].join(", ")})`,
);
console.log(
  `  ${faces.length} expressions moving ${n("moves")} points, ${n("springs")} springs with ${n("swings")} joints, ${n("bumpers")} colliders, ${n("holds")} constraints, ${(size / 1e6).toFixed(1)} MB`,
);
