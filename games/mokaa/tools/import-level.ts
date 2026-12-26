#!/usr/bin/env bun
// Turns a compiled level (.bsp) into a .kengi map:
//   bun games/mokaa/tools/import-level.ts <game folder> <level.bsp> <colours.json> <painted.json> <out.kengi>
// Only shapes, solid parts, lamps and starting places are taken. Surfaces get what paint.ts has painted for them, or our own materials,
// chosen by what they are made of, and their average colour, which colours.ts has measured.
import { Copies } from "../../../engine/scene/authoring/copies.ts";
import { corner, repeatingUv } from "../../../engine/scene/authoring/corner.ts";
import { Pack } from "../../../engine/scene/authoring/pack.ts";
import type { Frame } from "../../../engine/scene/authoring/thing.ts";
import { add, cross, dot, scale, subtract, unit, type Vector3 } from "../../../engine/scene/authoring/vectors.ts";
import { bankOf } from "./bank.ts";
import { parseVector, readBsp, type Brush, type Entity, type Model, type Prop, type Side, type Surface } from "./bsp.ts";
import { trianglesOf, type Net, type Point } from "./cells.ts";
import { addCrust } from "./crust.ts";
import type { Colours } from "./colours.ts";
import { flatten } from "./curve.ts";
import { laddersOf } from "./ladders.ts";
import { greeneryOf, GROWN, isPlant, UNITS } from "./greenery.ts";
import { netsOf } from "./ground.ts";
import { isLeafyWall, leafyWallsOf, postsBetween } from "./leafy-walls.ts";
import { FRESH_SNOW, materialOf, waterName, type Material, type Scan } from "./materials.ts";
import { Packs, plain } from "./packs.ts";
import type { Paintings } from "./paint.ts";
import { shapeOf, type Shape } from "./shape.ts";
import { tuftsBeside, type Triangle } from "./tufts.ts";
import { doorFor, isReplaced, thingFor, thingForBox, type Replaced } from "./things.ts";
import { watersOf } from "./water.ts";

const [game, input, measured, painted, output] = process.argv.slice(2);
if (!game || !input || !measured || !painted || !output) {
  console.error("bun games/mokaa/tools/import-level.ts <game folder> <level.bsp> <colours.json> <painted.json> <out.kengi>");
  process.exit(2);
}

/** People are 94 units tall there and 1.8 m here. */
const METRES = 1.8 / 94;

const SKY = 0x4;
const NOT_DRAWN = 0x80;
const FLAT_SURFACE = 1;
const CURVED_SURFACE = 2;

const SOLID = 0x1;
const STOPS_PLAYERS = 0x10000;

/** They only say where something happens: where it rains, where somebody can open a door. Everybody walks and shoots through them. */
const ONLY_REGIONS = /^(trigger_|func_(rain|ladder)$)/;

/** Round things are smooth, so their corners look a little past their sides. More than this is a mistake. */
const SLANTED = 0.2;

const PANE: Material = { kind: "glass", tint: [1, 1, 1], fitted: false, stuff: "glass", hasPane: false };

/** Below hedges and trees. */
const EARTH = groundOf({ name: "brown_mud_leaves_01", wide: 2, stuff: "earth" }, [0.085, 0.066, 0.042]);
const SNOW = groundOf(FRESH_SNOW, [0.75, 0.78, 0.82]);

/** The light of the sun has at least this brightness on a map by day. */
const DAY = 40;

/** The light one metre in front of a lamp, for each step of its strength there. */
const LAMP = 0.02;
/** Nobody sees less light than this, so a lamp reaches no farther. */
const DARK = 0.03;

/** Who starts there. */
const STARTS: Record<string, string> = { info_player_deathmatch: "anybody", info_player_allied: "allies", info_player_axis: "axis" };
/** The origin of a start is at the feet, and a place is the middle of a player. */
const FEET_TO_MIDDLE: Vector3 = [0, 0, 47];

const level = readBsp(await Bun.file(input).arrayBuffer());
const colours: Colours = await Bun.file(measured).json();
const paintings: Paintings = await Bun.file(painted).json();
const pack = new Pack();
/** The corners of the triangles for each material, so that each is drawn in one go. */
const groups = new Map<string, { material: Material; indices: number[] }>();
let skippedSurfaces = 0;
const skippedProps = new Set<string>();
/** Everything that grass grows on, in metres. */
const lawns: Triangle[] = [];
const replaced: Replaced[] = [];
const copies = new Copies();
let doorCount = 0;

importModels();
importGrounds();
const packs = await Packs.open(game);
await importProps(packs);
await importGreenery(packs);
writeParts();
copies.write(pack);
importEntities();
for (const water of watersOf(level, toMetres)) pack.add("waters", water);
for (const ladder of laddersOf(level, planeOf)) pack.add("regions", ladder);

const size = await pack.write(output);
report(output, size);

function groundOf(kind: Scan, tint: Vector3): Material {
  return { kind, tint, fitted: false, stuff: kind.stuff, hasPane: false };
}

function importModels(): void {
  /** What owns a part of the level that stands apart from the rest, like a barrel. Those parts are stored around zero. */
  const owners = new Map(
    level.entities.filter(entity => entity.model?.startsWith("*")).map(entity => [Number(entity.model!.slice(1)), entity]),
  );
  level.models.forEach((model, i) => {
    const { classname = "", origin } = owners.get(i) ?? {};
    const turns = classname === "func_rotatingdoor" && importDoor(model, parseVector(origin));
    if (!turns && !ONLY_REGIONS.test(classname)) importModel(model, parseVector(origin));
  });
}

/** The game opens and shuts it. Gives false for a gate that stays where it is. */
function importDoor(model: Model, origin: Vector3): boolean {
  const brushes = level.brushes.slice(model.firstBrush, model.firstBrush + model.brushes);
  const door = doorFor(level, brushes, plane => planeOf(plane, origin), doorCount);
  if (!door) return false;

  const hinge = toMetres(origin);
  const isOnLeft = dot(subtract(hinge, door.box.middle), door.frame.right) < 0;
  const frame = isOnLeft ? door.frame : turnedAround(door.frame);
  const stuff = stuffOf(brushes.flatMap(brush => level.sides.slice(brush.firstSide, brush.firstSide + brush.sides)));
  copies.loosen({ name: "door", thing: door.thing, frame, size: door.box.size, hinge, stuff });
  doorCount++;
  return true;
}

function turnedAround({ at, right, up, ahead }: Frame): Frame {
  return { at, right: scale(right, -1), up, ahead: scale(ahead, -1) };
}

function importModel(model: Model, origin: Vector3): void {
  for (const brush of level.brushes.slice(model.firstBrush, model.firstBrush + model.brushes)) {
    const found = thingForBox(level, brush, plane => planeOf(plane, origin), replaced.length);
    if (!found) continue;
    replaced.push(found);
    copies.stand(found.thing, found.frame);
  }

  for (const surface of level.surfaces.slice(model.firstSurface, model.firstSurface + model.surfaces)) {
    importSurface(surface, origin);
  }
  for (const brush of level.brushes.slice(model.firstBrush, model.firstBrush + model.brushes)) {
    if (stopsPlayers(brush.shader)) importBrush(brush, origin);
  }
}

function importGrounds(): void {
  for (const { shader, net } of netsOf(level.grounds)) importNet(net, shader, [0, 0, 0]);
}

function isDrawn(shader: number): boolean {
  const { name, flags } = level.shaders[shader]!;
  if (flags & (SKY | NOT_DRAWN) || waterName(name) || isLeafyWall(name) || /window\w*broken/.test(name)) return false;
  return !colours[plain(name)]?.onlyShines;
}

/** Things only bullets hit are left out. The sky stands around the whole map and keeps everybody in it. */
function stopsPlayers(shader: number): boolean {
  return (level.shaders[shader]!.contents & (SOLID | STOPS_PLAYERS)) !== 0;
}

function importSurface(surface: Surface, origin: Vector3): void {
  const points = level.vertices.slice(surface.firstVertex, surface.firstVertex + surface.vertices);
  const places = points.map(({ position }) => toMetres(add(position, origin)));
  if (replaced.some(one => isReplaced(one, surface.shader, places))) return;
  if (surface.kind === CURVED_SURFACE) importNet(flatten(points, surface.wide), surface.shader, origin);
  if (surface.kind === FLAT_SURFACE) {
    const indices = level.indices.slice(surface.firstIndex, surface.firstIndex + surface.indices);
    importSurfaces(placed(points, origin), indices, surface.shader);
  }
}

function importNet(net: Net, shader: number, origin: Vector3): void {
  const points = placed(net.points, origin);
  importSurfaces(points, trianglesOf(net.cells), shader);
  if (stopsPlayers(shader)) addCrust(pack, { points, cells: net.cells }, madeOf(shader).stuff);
}

function placed(points: Point[], origin: Vector3): Point[] {
  return points.map(({ position, normal, uv }) => ({ position: toMetres(add(position, origin)), normal: turn(normal), uv }));
}

function importSurfaces(points: Point[], indices: number[], shaderNumber: number): void {
  if (!isDrawn(shaderNumber)) return void skippedSurfaces++;

  const material = madeOf(shaderNumber);
  if (material.stuff === "grass") lawns.push(...trianglesIn(points, indices));
  importTriangles(points, indices, material);
}

function trianglesIn(points: Point[], indices: number[]): Triangle[] {
  const corners = indices.map(index => points[index]!.position);
  return Array.from({ length: corners.length / 3 }, (_, i) => corners.slice(i * 3, i * 3 + 3) as Triangle);
}

function importTriangles(points: Point[], indices: number[], material: Material): void {
  if (material.hasPane) importTriangles(points.map(setBack), indices, PANE);
  const group = indicesOf(material);
  const start = pack.count("vertices");
  const addCorner = ({ position, normal, uv }: Point) =>
    pack.add("vertices", corner(position, normal, material.fitted ? uv : repeatingUv(position, normal)));
  points.forEach(addCorner);

  for (let i = 0; i < indices.length; i += 3) {
    const [a, b, c] = indices.slice(i, i + 3) as Vector3;
    const corners = [points[a]!, points[b]!, points[c]!] as const;
    const facing = facingOf(corners);
    if (!facing) continue;

    const agrees = corners.map(({ normal }) => dot(normal, facing));
    const isBack = agrees[0]! + agrees[1]! + agrees[2]! < 0;
    // Some shapes of the original say that light falls along a side and not onto it.
    const [first, second, third] = agrees.every(share => Math.abs(share) > SLANTED)
      ? [start + a, start + b, start + c]
      : corners.map(point => addCorner({ ...point, normal: isBack ? scale(facing, -1) : facing }));

    if (isBack) group.push(first!, third!, second!);
    else group.push(first!, second!, third!);
  }
}

/** Panes are a little behind their frames. */
function setBack({ position, normal, uv }: Point): Point {
  return { position: subtract(position, scale(normal, 0.015)), normal, uv };
}

/** Which way a triangle looks, when it has any size. */
function facingOf([first, second, third]: readonly [Point, Point, Point]): Vector3 | undefined {
  const across = cross(subtract(second.position, first.position), subtract(third.position, first.position));
  return Math.hypot(...across) > 1e-9 ? unit(across) : undefined;
}

function indicesOf(material: Material): number[] {
  const key = JSON.stringify(material);
  if (!groups.has(key)) groups.set(key, { material, indices: [] });
  return groups.get(key)!.indices;
}

function planeOf(plane: number, origin: Vector3): { normal: Vector3; far: number } {
  const { normal, far } = level.planes[plane]!;
  return { normal: turn(normal), far: (far + dot(normal, origin)) * METRES };
}

function importBrush(brush: Brush, origin: Vector3): void {
  const low: Vector3 = [-Infinity, -Infinity, -Infinity];
  const high: Vector3 = [Infinity, Infinity, Infinity];
  const first = pack.count("faces");

  const sides = level.sides.slice(brush.firstSide, brush.firstSide + brush.sides);
  for (const side of sides) {
    const { normal, far } = planeOf(side.plane, origin);
    pack.add("faces", { normal, far });

    normal.forEach((value, axis) => {
      if (value > 0.9999) high[axis] = Math.min(high[axis]!, far);
      if (value < -0.9999) low[axis] = Math.max(low[axis]!, -far);
    });
  }
  if (![...low, ...high].every(Number.isFinite)) throw new Error("a solid part has no end");

  const { flags, contents } = level.shaders[brush.shader]!;
  const letsRaysThrough = !(contents & SOLID) || (flags & SKY) !== 0;
  pack.add("solids", { low, high, first, planes: { count: brush.sides, lets_rays_through: letsRaysThrough }, stuff: stuffOf(sides) });
}

/** What most of its visible sides are made of. */
function stuffOf(sides: Side[]): string {
  const counts = new Map<string, number>();
  for (const { shader } of sides) {
    if (isDrawn(shader)) counts.set(madeOf(shader).stuff, (counts.get(madeOf(shader).stuff) ?? 0) + 1);
  }
  return [...counts].sort(([, a], [, b]) => b - a)[0]?.[0] ?? "unknown";
}

function madeOf(shader: number): Material {
  const { name, flags } = level.shaders[shader]!;
  return materialOf(name, colours, paintings, flags);
}

function writeParts(): void {
  for (const { material, indices } of groups.values()) {
    const first = pack.count("indices");
    for (const index of indices) pack.add("indices", index);
    const { kind, tint } = material;
    const known = typeof kind === "string" ? kind : pack.scan(kind.name, kind.wide, material.fitted ? "dyed" : "matched");
    pack.add("parts", { first, count: indices.length, material: pack.add("material", { tint, kind: known }) });
  }
}

function importEntities(): void {
  for (const entity of level.entities) {
    const { classname = "", origin, angle } = entity;
    const name = STARTS[classname];
    if (name) {
      // Yaw 0 looks along x there and along -z here.
      const yaw = radians(Number(angle ?? 0) - 90);
      pack.add("places", { position: toMetres(add(parseVector(origin), FEET_TO_MIDDLE)), yaw, pitch: 0, name });
    }
    if (classname === "worldspawn") importSun(entity);
    if (classname === "light") importLamp(entity);
  }
}

/** Where a lamp has a target, it shines into a cone that is `radius` wide when it gets there. */
function importLamp({ origin, light, _color, radius, target }: Entity): void {
  const color = scale(parseVector(_color ?? "1 1 1").map(value => Math.max(value, 0) ** 2.2) as Vector3, Number(light ?? 300) * LAMP);
  const strongest = Math.max(...color);
  if (!(strongest > 0)) return;

  const position = toMetres(parseVector(origin));
  const lamp = { position, reach: Math.sqrt(strongest / DARK), color };
  const aim = level.entities.find(entity => target !== undefined && entity.targetname === target);
  const way = aim ? subtract(toMetres(parseVector(aim.origin)), position) : ([0, 0, 0] as Vector3);
  const far = Math.hypot(...way);
  if (far === 0) return void pack.add("lamps", { ...lamp, ahead: [0, -1, 0], narrow: -1 });
  pack.add("lamps", { ...lamp, ahead: unit(way), narrow: Math.cos(Math.atan((Number(radius ?? 64) * METRES) / far)) });
}

/** The game looks for it by its name. A dark one shines on a map at night: it is our moon, which is always across from the sun. */
function importSun({ sundirection, suncolor }: Entity): void {
  if (!sundirection) return;

  const [pitch, yaw] = parseVector(sundirection).map(radians) as Vector3;
  const toLight = turn([Math.cos(pitch) * Math.cos(yaw), Math.cos(pitch) * Math.sin(yaw), -Math.sin(pitch)]);
  const isNight = Math.max(...parseVector(suncolor ?? "70 70 70")) < DAY;
  // Some levels put a dark one under the ground themselves.
  const isAbove = toLight[1] > 0;
  const [x, y, z] = scale(toLight, isNight === isAbove ? -1 : 1);
  pack.add("places", { position: [0, 0, 0], yaw: Math.atan2(-x, -z), pitch: Math.asin(y), name: "sun" });
}

async function importGreenery(packs: Packs): Promise<void> {
  const walls = leafyWallsOf(level);
  for (const wall of walls) {
    const { points, cells } = bankOf(wall, UNITS);
    importTriangles(placed(points, [0, 0, 0]), trianglesOf(cells), wall.kind === "snowy wood" ? SNOW : EARTH);
  }
  for (const { kind, foot, yaw, high } of await greeneryOf(level, walls, packs)) {
    pack.stand(pack.kind(kind), toMetres(foot), yaw, high / GROWN[kind]);
  }
  const posts = walls.flatMap(wall => wall.posts.slice(1).flatMap((to, i) => postsBetween(wall.posts[i]!, to)));
  for (const { foot, yaw, high } of tuftsBeside(
    posts.map(({ foot }) => toMetres(foot)),
    lawns,
  )) {
    pack.stand(pack.kind("tuft"), foot, yaw, high / GROWN.tuft);
  }
}

/** What stands around: furniture, lamps, vehicles. */
async function importProps(packs: Packs): Promise<void> {
  const shapes = new Map<string, Shape | undefined>();
  const counts = new Map<string, number>();
  for (const prop of level.props) {
    const model = plain(prop.model);
    if (isPlant(model)) continue;

    const count = counts.get(model) ?? 0;
    const thing = thingFor(model, count);
    if (thing) {
      counts.set(model, count + 1);
      copies.stand(thing, frameOf(prop));
      continue;
    }

    if (!shapes.has(model)) shapes.set(model, await shapeOf(packs, model));
    const shape = shapes.get(model);
    if (!shape) skippedProps.add(model);
    for (const { shader, points, indices } of shape?.surfaces ?? []) {
      if (colours[shader]?.onlyShines) continue;
      importTriangles(stood(points, prop), indices, materialOf(shader, colours, paintings));
    }
  }
}

function frameOf({ origin, angles, scale: size }: Prop): Frame {
  const [ahead, left, up] = axesOf(angles).map(way => scale(turn(way), size)) as [Vector3, Vector3, Vector3];
  return { at: toMetres(origin), right: scale(left, -1), up, ahead };
}

/** Turned and moved to where the level wants it. */
function stood(points: Point[], { origin, angles, scale: size }: Prop): Point[] {
  const [forward, left, above] = axesOf(angles);
  const turned = ([x, y, z]: Vector3) => add(add(scale(forward, x), scale(left, y)), scale(above, z));
  return placed(
    points.map(({ position, normal, uv }) => ({ position: scale(turned(position), size), normal: turned(normal), uv })),
    origin,
  );
}

/** Forward, left and up of something with these angles in degrees: down, to the left, and leaning to the right. */
function axesOf(angles: Vector3): [Vector3, Vector3, Vector3] {
  const [pitch, yaw, roll] = angles.map(radians) as Vector3;
  const [sp, cp, sy, cy, sr, cr] = [Math.sin(pitch), Math.cos(pitch), Math.sin(yaw), Math.cos(yaw), Math.sin(roll), Math.cos(roll)];
  return [
    [cp * cy, cp * sy, -sp],
    [sr * sp * cy - cr * sy, sr * sp * sy + cr * cy, sr * cp],
    [cr * sp * cy + sr * sy, cr * sp * sy - sr * cy, cr * cp],
  ];
}

function report(path: string, size: number): void {
  const parts = [
    `${pack.count("vertices")} points`,
    `${pack.count("indices") / 3} triangles`,
    `${groups.size} materials`,
    `${pack.count("solids")} solid parts`,
    `${pack.count("places")} starting places`,
    `${pack.count("lamps")} lamps`,
    `${pack.count("waters")} waters`,
    `${level.props.length} props, ${pack.count("copies")} copies of ${pack.count("kinds")} things, ${skippedProps.size} kinds without a shape`,
    `${skippedSurfaces} surfaces left out`,
    `${(size / 1e6).toFixed(1)} MB`,
  ];
  console.log(`${path}: ${parts.join(", ")}`);
}

/** z is up there, y is up here. */
function turn([x, y, z]: Vector3): Vector3 {
  return [x, z, -y];
}

function toMetres(position: Vector3): Vector3 {
  return turn(position).map(value => value * METRES) as Vector3;
}

function radians(degrees: number): number {
  return (degrees * Math.PI) / 180;
}
