#!/usr/bin/env bun
// Turns a compiled level (.bsp, version 19) into a .kengi map:  bun tools/map.ts <level.bsp> <out.kengi>
// Only shapes, solid parts, lamps and starting places are taken. Surfaces get our own materials, chosen by what they are made of.
import { Bytes, putVertex, writePack, type V3 } from "./pack.ts";

const [input, output] = process.argv.slice(2);
if (!input || !output) {
  console.error("bun tools/map.ts <level.bsp> <out.kengi>");
  process.exit(2);
}
/** People are 94 units tall there and 1.8 m here. */
const METRES = 1.8 / 94;
const file = await Bun.file(input).arrayBuffer();
const all = new DataView(file);
if (all.getUint32(0, true) !== 0x35313032 || all.getInt32(4, true) !== 19) throw new Error("not a version 19 level");

const enum Lump {
  Shaders,
  Planes,
  Lightmaps,
  Surfaces,
  Vertices,
  Indices,
  Sides = 11,
  Brushes,
  Models,
  Entities,
  Props = 25,
}
function lump(which: number): DataView {
  return new DataView(file, all.getInt32(12 + which * 8, true), all.getInt32(16 + which * 8, true));
}
function rows<T>(which: number, size: number, read: (d: DataView, at: number) => T): T[] {
  const d = lump(which);
  return Array.from({ length: Math.floor(d.byteLength / size) }, (_, i) => read(d, i * size));
}
const int = (d: DataView, at: number) => d.getInt32(at, true);
const float = (d: DataView, at: number) => d.getFloat32(at, true);
const vec = (d: DataView, at: number): V3 => [float(d, at), float(d, at + 4), float(d, at + 8)];
function text(d: DataView, at: number, size: number): string {
  const bytes = new Uint8Array(d.buffer, d.byteOffset + at, size);
  const end = bytes.indexOf(0);
  return new TextDecoder("latin1").decode(end < 0 ? bytes : bytes.subarray(0, end));
}
/** z is up there, y is up here. */
const turn = ([x, y, z]: V3): V3 => [x, z, -y];
const place = (p: V3): V3 => turn(p).map(v => v * METRES) as V3;
const add = (a: V3, b: V3): V3 => [a[0] + b[0], a[1] + b[1], a[2] + b[2]];

// ---- materials: ours, never the original pictures ----

/** Must match `Kind` in shaders/room.slang. */
const KINDS = ["plaster", "brick", "concrete", "wood", "metal", "gravel", "dirt", "crate", "door", "barrel", "fence", "tiles"] as const;
type Kind = (typeof KINDS)[number];
interface Material {
  kind: Kind;
  tint: V3;
  fitted: boolean;
}

function materialOf(name: string, flags: number): Material {
  const short = name.split("/").at(-1)!;
  const is = (r: RegExp) => r.test(short);
  const m = (kind: Kind, tint: V3, fitted = false): Material => ({ kind, tint, fitted });
  if (is(/fence/)) return m("fence", [0.5, 0.5, 0.48], true);
  if (is(/crate|^cr1_/)) return m("crate", is(/reinforced/) ? [0.36, 0.38, 0.26] : [0.62, 0.47, 0.3], true);
  if (is(/door|gate/)) return m("door", is(/bunker/) ? [0.32, 0.36, 0.34] : [0.36, 0.24, 0.16], true);
  if (is(/^black_/)) return m("barrel", [0.42, 0.16, 0.1], true);
  if (is(/brick/)) return m("brick", [0.55, 0.32, 0.24]);
  if (is(/floor|plank|wood|trm/) && flags & 0x4000) return m("wood", is(/drk|cabinet/) ? [0.26, 0.17, 0.11] : [0.45, 0.33, 0.22]);
  if (is(/tudor.*w_|flatw/)) return m("plaster", [0.72, 0.72, 0.7]);
  if (is(/tudor|grand|argento|fltwall/))
    return m("plaster", is(/argento/) ? [0.66, 0.6, 0.48] : is(/fltwall/) ? [0.55, 0.57, 0.5] : [0.74, 0.66, 0.52]);
  if (is(/conc|bunk/)) return m("concrete", is(/ceiling|roof/) ? [0.42, 0.43, 0.42] : [0.55, 0.54, 0.5]);
  if (flags & 0x8000) return m("metal", is(/pipe/) ? [0.34, 0.22, 0.16] : [0.4, 0.42, 0.42]);
  if (flags & 0x4000) return m("wood", [0.45, 0.33, 0.22]);
  if (flags & 0x20000) return m("dirt", [0.4, 0.32, 0.23]);
  if (flags & 0x1800000) return m("gravel", [0.46, 0.42, 0.36]);
  return m("concrete", [0.52, 0.5, 0.46]);
}
const SKY = 0x4,
  NODRAW = 0x80;
const shaders = rows(Lump.Shaders, 140, (d, at) => ({ name: text(d, at, 64), flags: int(d, at + 64), contents: int(d, at + 68) }));

// ---- entities ----

type Entity = Record<string, string>;
const entityText = text(lump(Lump.Entities), 0, lump(Lump.Entities).byteLength);
const entities = [...entityText.matchAll(/\{([^}]*)\}/g)].map(
  block => Object.fromEntries([...block[1]!.matchAll(/"([^"]*)"\s+"([^"]*)"/g)].map(m => [m[1]!, m[2]!])) as Entity,
);
const numbers = (s = "0 0 0"): V3 => s.split(/\s+/).map(Number) as V3;
/** Barrels and other parts that stand apart from the level are stored around zero. */
const originOf = new Map(entities.filter(e => e.model?.startsWith("*")).map(e => [Number(e.model!.slice(1)), numbers(e.origin)]));

// ---- shapes ----

const planes = rows(Lump.Planes, 16, (d, at) => ({ normal: vec(d, at), far: float(d, at + 12) }));
const sides = rows(Lump.Sides, 12, (d, at) => int(d, at));
const brushes = rows(Lump.Brushes, 12, (d, at) => ({ first: int(d, at), count: int(d, at + 4), shader: int(d, at + 8) }));
const models = rows(Lump.Models, 40, (d, at) => ({
  firstSurface: int(d, at + 24),
  surfaces: int(d, at + 28),
  firstBrush: int(d, at + 32),
  brushes: int(d, at + 36),
}));
const points = rows(Lump.Vertices, 44, (d, at) => ({
  position: vec(d, at),
  uv: [float(d, at + 12), float(d, at + 16)] as [number, number],
  normal: vec(d, at + 28),
}));
const order = rows(Lump.Indices, 4, int);
const surfaces = rows(Lump.Surfaces, 108, (d, at) => ({
  shader: int(d, at),
  kind: int(d, at + 8),
  firstVertex: int(d, at + 12),
  vertices: int(d, at + 16),
  firstIndex: int(d, at + 20),
  indices: int(d, at + 24),
}));

const vertices = new Bytes(),
  indices = new Bytes(),
  parts = new Bytes(),
  materials = new Bytes(),
  solids = new Bytes(),
  faces = new Bytes();
/** Triangles for each material, so that each is drawn in one go. */
const groups = new Map<string, { material: Material; list: number[] }>();
let count = 0,
  skipped = 0,
  solidCount = 0;

models.forEach((model, which) => {
  const move = originOf.get(which) ?? [0, 0, 0];
  for (const s of surfaces.slice(model.firstSurface, model.firstSurface + model.surfaces)) {
    const shader = shaders[s.shader]!;
    if (shader.flags & (SKY | NODRAW) || /treeline/.test(shader.name) || s.kind !== 1) {
      skipped++;
      continue;
    }
    const material = materialOf(shader.name, shader.flags);
    const key = JSON.stringify(material);
    if (!groups.has(key)) groups.set(key, { material, list: [] });
    const { list } = groups.get(key)!;
    for (let i = 0; i < s.vertices; i++) {
      const p = points[s.firstVertex + i]!;
      const position = place(add(p.position, move)),
        n = turn(p.normal);
      // Walls and floors repeat every metre of the world. Crates and doors keep how their picture was fitted.
      const across: [number, number] =
        Math.abs(n[1]) > 0.7
          ? [position[0], position[2]]
          : Math.abs(n[0]) > Math.abs(n[2])
            ? [position[2], -position[1]]
            : [position[0], -position[1]];
      putVertex(vertices, { position, normal: n, uv: material.fitted ? p.uv : across });
    }
    for (let i = 0; i < s.indices; i += 3) {
      const [a, b, c] = [0, 1, 2].map(k => order[s.firstIndex + i + k]!) as V3;
      const [p, q, r] = [a, b, c].map(k => points[s.firstVertex + k]!) as [(typeof points)[0], (typeof points)[0], (typeof points)[0]];
      const u = p!.position.map((v, k) => q!.position[k]! - v),
        v = p!.position.map((w, k) => r!.position[k]! - w);
      const facing =
        (u[1]! * v[2]! - u[2]! * v[1]!) * p!.normal[0] +
        (u[2]! * v[0]! - u[0]! * v[2]!) * p!.normal[1] +
        (u[0]! * v[1]! - u[1]! * v[0]!) * p!.normal[2];
      list.push(count + a, count + (facing > 0 ? b : c), count + (facing > 0 ? c : b));
    }
    count += s.vertices;
  }
  for (const b of brushes.slice(model.firstBrush, model.firstBrush + model.brushes)) {
    // 1 is solid, 0x10000 stops players only. Things only bullets hit are left out.
    const contents = shaders[b.shader]!.contents;
    if (!(contents & 0x10001) || shaders[b.shader]!.flags & SKY) continue;
    const low: V3 = [-Infinity, -Infinity, -Infinity],
      high: V3 = [Infinity, Infinity, Infinity];
    const first = faces.size / 16;
    for (let i = 0; i < b.count; i++) {
      const plane = planes[sides[b.first + i]!]!;
      const n = turn(plane.normal),
        far = (plane.far + plane.normal.reduce((sum, v, k) => sum + v * move[k]!, 0)) * METRES;
      faces.f32(...n, far);
      n.forEach((v, k) => {
        if (v > 0.9999) high[k] = Math.min(high[k]!, far);
        if (v < -0.9999) low[k] = Math.max(low[k]!, -far);
      });
    }
    if (![...low, ...high].every(Number.isFinite)) throw new Error("a solid part has no end");
    solids
      .f32(...low)
      .u32(first)
      .f32(...high)
      .u32(b.count | (contents & 1 ? 0 : 1 << 31));
    solidCount++;
  }
});

let first = 0;
[...groups.values()].forEach(({ material, list }, i) => {
  for (const v of list) indices.u32(v);
  parts.u32(first, list.length, i, 0);
  first += list.length;
  materials.f32(...material.tint).u32(KINDS.indexOf(material.kind));
});

// ---- where things stand ----

const spawns = new Bytes(),
  lamps = new Bytes(),
  props = new Bytes();
const TEAMS: Record<string, number> = { info_player_deathmatch: 0, info_player_allied: 1, info_player_axis: 2 };
for (const e of entities) {
  const team = TEAMS[e.classname ?? ""];
  // Yaw 0 looks along x there and along -z here.
  if (team !== undefined)
    spawns.f32(...place(add(numbers(e.origin), [0, 0, 47])), ((Number(e.angle ?? 0) - 90) * Math.PI) / 180).u32(team, 0, 0, 0);
  if (e.classname === "light" && Number(e.light) < 1000) lamps.f32(...place(numbers(e.origin)), Number(e.light) * METRES * 5);
}
const names: string[] = [];
rows(Lump.Props, 164, (d, at) => ({
  model: text(d, at, 128),
  origin: vec(d, at + 128),
  angles: vec(d, at + 140),
  scale: float(d, at + 152),
})).forEach(p => {
  const name = p.model.split("/").at(-1)!.replace(".tik", "");
  if (!names.includes(name)) names.push(name);
  props
    .f32(...place(p.origin), (p.angles[1] * Math.PI) / 180)
    .f32(p.angles[0], p.angles[2], p.scale)
    .u32(names.indexOf(name));
});

const bytes = await writePack(output, {
  vertices,
  indices,
  parts,
  material: materials,
  solids,
  faces,
  spawns,
  lamps,
  props,
  propname: new Bytes().add(new TextEncoder().encode(names.join("\n"))),
});
console.log(
  `${output}: ${count} points, ${first / 3} triangles, ${groups.size} materials, ${solidCount} solid parts, ${spawns.size / 32} starting places, ${lamps.size / 16} lamps, ${props.size / 32} props, ${skipped} surfaces left out, ${(bytes / 1e6).toFixed(1)} MB`,
);
