// Qantara Station: our own first map. An old railway station with a sunken track, a tunnel below it, a market on the south side.
// engine/kengi makes it when it is needed. By hand: bun games/mokaa/station.ts <out.kengi>
//
// The track runs along x. North is -z: the station building is there, and the market is across the track. The ground is at height 0.
import { Level, look, type Look, type Opening } from "../../engine/scene/authoring/shapes.ts";
import type { Vector2, Vector3 } from "../../engine/scene/authoring/vectors.ts";

const sand = look("soil", 0.62, 0.49, 0.33);
const ballast = look("gravel", 0.36, 0.33, 0.3);
const paving = look("tiles", 0.55, 0.48, 0.38);
const ochre = look("plaster", 0.7, 0.5, 0.29);
const lime = look("plaster", 0.7, 0.66, 0.56);
const blue = look("plaster", 0.27, 0.44, 0.5);
const clay = look("plaster", 0.56, 0.38, 0.26);
const stone = look("concrete", 0.52, 0.47, 0.38);
const brick = look("brick", 0.52, 0.3, 0.2);
const timber = look("planks", 0.36, 0.23, 0.13);
const darkTimber = look("planks", 0.22, 0.14, 0.09);
const greenTimber = look("planks", 0.17, 0.32, 0.25);
const iron = look("metal", 0.3, 0.31, 0.32);
const rustyIron = look("metal", 0.42, 0.36, 0.31);
const crate = look("framed", 0.58, 0.42, 0.24);
const door = look("boards", 0.2, 0.36, 0.38);
const drum = look("ribbed", 0.18, 0.3, 0.42);

/** The map reaches this far from the middle along x and along z. */
const HALF_LENGTH = 30;
const HALF_WIDTH = 24;

/** The outer walls of the station building. */
const WEST = -12;
const EAST = 12;
const NORTH = -21;
const SOUTH = -14;
const ARCADE = -11.4;

const level = new Level();

for (const side of [-1, 1]) groundBeside(side);
trenchAndTunnel();

track();
wagon(-7.5, true);
wagon(1.2, false);
wagon(13, true);

groundFloor();
upperFloor();
arcade();
stationLamps();
stationFurniture();
looseCrates();
for (const side of [-1, 1]) for (const x of [-15, 15]) platform(x, side);

house({ x: -22, z: 12, width: 7, depth: 5, height: 3.2, look: clay, doors: { north: 2, east: 3 } });
house({ x: -12.5, z: 12, width: 6, depth: 5, height: 3.6, look: blue, doors: { north: 3, south: 2 } });
house({ x: -4, z: 13, width: 7, depth: 6, height: 3.3, look: lime, doors: { north: 3.5, west: 4, east: 2 } });
house({ x: 5.5, z: 12, width: 6, depth: 5, height: 3.4, look: clay, doors: { north: 2, south: 4 } });
house({ x: 14, z: 12, width: 8, depth: 6, height: 3.6, look: ochre, doors: { north: 4, west: 3, south: 5 } });
marketStall(-8, 10.2, look("planks", 0.55, 0.16, 0.12));
marketStall(8, 10.2, look("planks", 0.7, 0.52, 0.2));
marketStall(18, 10.2, look("planks", 0.18, 0.34, 0.42));
marketStall(-18, 10.2, look("planks", 0.62, 0.56, 0.42));
backLaneWalls();

waterTower(22, -15);
crates();
drums();
goodsShed();

outerWalls();
trackGates();
startingPlaces();

await level.write(process.argv[2] ?? `${import.meta.dirname}/.made/station.kengi`);

/** One side of the track, with a hole for the stairs down to the tunnel. `side` is the sign of z. */
function groundBeside(side: number): void {
  level.block([-HALF_LENGTH, -1.3, 3 * side], [HALF_LENGTH, 0, 4 * side], stone);
  for (const end of [-1, 1]) level.block([HALF_LENGTH * end, -0.5, 4 * side], [2 * end, 0, 9.4 * side], paving);
  level.block([-HALF_LENGTH, -0.5, 9.4 * side], [HALF_LENGTH, 0, HALF_WIDTH * side], sand);

  level.stairs([0, -3.6, 4 * side], "z", 4, 18, 0.2, 0.3 * side, stone);
  for (const end of [-1, 1]) {
    level.block([2 * end, -3.6, 4 * side], [2.4 * end, -0.5, 9.4 * side], brick);
    // Low walls around the hole, so nobody falls in by accident.
    level.block([2 * end, 0, 4.2 * side], [2.3 * end, 0.9, 9.4 * side], stone);
  }
  level.block([-2.3, 0, 4 * side], [2.3, 0.9, 4.3 * side], stone);
}

function trenchAndTunnel(): void {
  level.block([-HALF_LENGTH, -1.6, -3], [HALF_LENGTH, -1.0, 3], ballast);

  level.block([-2.4, -4, -9.4], [2.4, -3.6, 9.4], stone);
  for (const side of [-1, 1]) level.block([2 * side, -3.6, -4], [2.4 * side, -1.3, 4], brick);
  for (const z of [-3.2, 0, 3.2]) level.lamp([0, -1.75, z], 6);
}

function track(): void {
  for (const z of [-0.75, 0.75]) level.block([-HALF_LENGTH, -0.95, z - 0.04], [HALF_LENGTH, -0.8, z + 0.04], rustyIron);
  for (let x = -HALF_LENGTH + 0.4; x < HALF_LENGTH; x += 0.75) level.block([x - 0.12, -1, -1.3], [x + 0.12, -0.94, 1.3], darkTimber);

  const waysOut = [
    { x: -16, side: -1 },
    { x: 16, side: 1 },
    { x: -24, side: 1 },
    { x: 24, side: -1 },
  ];
  for (const { x, side } of waysOut) level.stairs([x, -1, 1.5 * side], "z", 2, 5, 0.2, 0.3 * side, stone);
}

/** A goods wagon. With its doors open it is cover and a way across. */
function wagon(x: number, open: boolean): void {
  const [back, front] = [x - 4, x + 4];

  level.block([back, -0.45, -1.35], [front, -0.2, 1.35], iron);
  for (const wheel of [-2.9, -2, 2, 2.9])
    for (const z of [-0.75, 0.75]) level.block([x + wheel - 0.38, -0.95, z - 0.07], [x + wheel + 0.38, -0.45, z + 0.07], iron);

  level.block([back, -0.2, -1.35], [front, -0.1, 1.35], darkTimber);
  const doors: Opening[] = open ? [{ at: 4, width: 2.2, top: 2.1 }] : [];
  for (const z of [-1.3, 1.3]) level.wall([back, z], [front, z], -0.1, 2.3, 0.1, greenTimber, doors);
  for (const end of [-3.95, 3.95]) level.block([x + end - 0.05, -0.1, -1.25], [x + end + 0.05, 2.3, 1.25], greenTimber);
  level.block([x - 4.1, 2.3, -1.5], [x + 4.1, 2.42, 1.5], iron);
}

function groundFloor(): void {
  level.block([WEST - 0.3, 0, NORTH - 0.3], [EAST + 0.3, 0.12, -11.2], paving);

  level.wall([WEST, SOUTH], [EAST, SOUTH], 0.12, 4, 0.4, ochre, [
    ...[2, 6, 18, 22].map(at => ({ at, width: 1.3, bottom: 0.9, top: 2.4, arch: true })),
    { at: 10, width: 1.6, top: 2.7, arch: true },
    { at: 14, width: 1.6, top: 2.7, arch: true },
  ]);
  level.wall([WEST, NORTH], [EAST, NORTH], 0.12, 4, 0.4, ochre, [
    { at: 4, width: 1.4, top: 2.4 },
    { at: 12, width: 1.4, bottom: 1, top: 2.4 },
    { at: 20, width: 1.4, top: 2.4 },
  ]);
  for (const x of [WEST, EAST]) level.wall([x, NORTH], [x, SOUTH], 0.12, 4, 0.4, ochre, [{ at: 3.5, width: 1.5, top: 2.5, arch: true }]);

  level.wall([-4, NORTH], [-4, SOUTH], 0.12, 4, 0.25, lime, [{ at: 5, width: 1.5, top: 2.4 }]);
  level.wall([4, NORTH], [4, SOUTH], 0.12, 4, 0.25, lime, [{ at: 2, width: 1.5, top: 2.4 }]);
}

function upperFloor(): void {
  // The floor is open above the stairs in the east room.
  level.block([WEST, 4, NORTH], [6.2, 4.25, SOUTH], timber);
  level.block([6.2, 4, NORTH], [EAST, 4.25, -18.6], timber);
  level.block([6.2, 4, -17], [EAST, 4.25, SOUTH], timber);
  level.stairs([6.2 + 5.4, 0.12, -17.8], "x", 1.5, 18, 0.2294, -0.3, darkTimber);

  const southWindows = [2, 6, 10, 14, 18, 22].map(at => ({ at, width: 1.3, bottom: 0.9, top: 2.4, arch: true }));
  const northWindows = [4, 12, 20].map(at => ({ at, width: 1.4, bottom: 1, top: 2.4 }));
  level.wall([WEST, SOUTH], [EAST, SOUTH], 4.25, 7.6, 0.4, ochre, southWindows);
  level.wall([WEST, NORTH], [EAST, NORTH], 4.25, 7.6, 0.4, ochre, northWindows);
  level.wall([WEST, NORTH], [WEST, SOUTH], 4.25, 7.6, 0.4, ochre, [{ at: 3.5, width: 1.3, bottom: 0, top: 2.3 }]);
  level.wall([EAST, NORTH], [EAST, SOUTH], 4.25, 7.6, 0.4, ochre, [{ at: 3.5, width: 1.3, bottom: 0.9, top: 2.3 }]);
  level.wall([-2, NORTH], [-2, SOUTH], 4.25, 7.6, 0.25, lime, [{ at: 5.2, width: 1.5, top: 2.3 }]);

  level.block([WEST - 0.5, 7.6, NORTH - 0.5], [EAST + 0.5, 7.9, SOUTH + 0.5], stone);
}

/** A covered walk in front of the building, with a balcony above it. */
function arcade(): void {
  const arches = [2, 6, 10, 14, 18, 22].map(at => ({ at, width: 3, top: 3.1, arch: true }));
  level.wall([WEST, ARCADE], [EAST, ARCADE], 0.12, 3.8, 0.45, lime, arches);

  level.block([WEST - 0.2, 3.8, -11.7], [EAST + 0.2, 4.0, -14.2], stone);
  level.wall([WEST, ARCADE], [EAST, ARCADE], 4, 4.9, 0.25, lime);
  level.stairs([WEST - 6.2, 0, -12.7], "x", 1.8, 20, 0.2, 0.3, stone);
}

function stationLamps(): void {
  level.lamp([-8, 3.6, -17.5], 7);
  level.lamp([0, 3.6, -17.5], 7);
  level.lamp([9, 3.6, -15.5], 7);
  for (const x of [-10, -2, 6]) level.lamp([x, 3.4, -12.7], 5);
}

function stationFurniture(): void {
  // The ticket desk.
  level.block([-2.6, 0.12, -19.2], [2.6, 1.2, -18.6], timber);

  // Benches.
  for (const x of [-10, -7]) level.block([x, 0.12, -16], [x + 2, 0.55, -15.4], darkTimber);

  level.box([-9.5, 4.25, -19], [1.1, 1.1, 1.1], crate, 0.2);
  level.box([2.5, 4.25, -16], [1.1, 1.1, 1.1], crate, -0.4);
}

/** Half a platform: a canopy on iron posts, a bench and luggage. `side` is the sign of z. */
function platform(x: number, side: number): void {
  for (const post of [-6, 0, 6]) level.block([x + post - 0.09, 0, 5.4 * side - 0.09], [x + post + 0.09, 3.2, 5.4 * side + 0.09], iron);
  canopy(x - 7, x + 7, 3.4 * side, 7.4 * side);

  level.block([x - 1.2, 0, 6.6 * side], [x + 1.2, 0.45, 7.1 * side], timber);
  level.box([x + 3.4, 0, 6.3 * side], [1, 0.9, 1], crate, 0.3);
  level.box([x - 3.8, 0, 6.7 * side], [0.9, 0.5, 0.6], darkTimber, 0.7);
}

/** A roof that rises from `near` the track to `far` from it. */
function canopy(west: number, east: number, near: number, far: number): void {
  const lowNearWest: Vector3 = [west, 3.2, near];
  const lowNearEast: Vector3 = [east, 3.2, near];
  const lowFarEast: Vector3 = [east, 3.6, far];
  const lowFarWest: Vector3 = [west, 3.6, far];
  const highNearWest: Vector3 = [west, 3.32, near];
  const highNearEast: Vector3 = [east, 3.32, near];
  const highFarEast: Vector3 = [east, 3.72, far];
  const highFarWest: Vector3 = [west, 3.72, far];

  level.shape(
    [
      [lowNearWest, lowNearEast, lowFarEast, lowFarWest],
      [highNearWest, highNearEast, highFarEast, highFarWest],
      [lowNearWest, lowNearEast, highNearEast, highNearWest],
      [lowFarWest, lowFarEast, highFarEast, highFarWest],
      [lowNearWest, lowFarWest, highFarWest, highNearWest],
      [lowNearEast, lowFarEast, highFarEast, highNearEast],
    ],
    greenTimber,
  );
}

interface House {
  /** The north west corner. */
  x: number;
  z: number;
  width: number;
  depth: number;
  height: number;
  look: Look;
  /** Where the door is in each wall that has one, from its west or north end. */
  doors: { south?: number; north?: number; east?: number; west?: number };
}

function house({ x, z, width, depth, height, look, doors }: House): void {
  const northWest: Vector2 = [x, z];
  const northEast: Vector2 = [x + width, z];
  const southWest: Vector2 = [x, z + depth];
  const southEast: Vector2 = [x + width, z + depth];

  level.wall(northWest, northEast, 0, height, 0.35, look, houseOpenings(doors.north, width));
  level.wall(southWest, southEast, 0, height, 0.35, look, houseOpenings(doors.south, width));
  level.wall(northWest, southWest, 0, height, 0.35, look, houseOpenings(doors.west, depth));
  level.wall(northEast, southEast, 0, height, 0.35, look, houseOpenings(doors.east, depth));

  level.block([x - 0.2, height, z - 0.2], [x + width + 0.2, height + 0.2, z + depth + 0.2], timber);
  level.wall(northWest, northEast, height + 0.2, height + 0.7, 0.3, look);
  level.wall(southWest, southEast, height + 0.2, height + 0.7, 0.3, look);
  level.wall(northWest, southWest, height + 0.2, height + 0.7, 0.3, look);
  level.wall(northEast, southEast, height + 0.2, height + 0.7, 0.3, look);

  level.lamp([x + width / 2, height - 0.4, z + depth / 2], 6);
}

/** A wall with a door also gets a window, where there is room for it. */
function houseOpenings(doorAt: number | undefined, wallLength: number): Opening[] {
  if (doorAt === undefined) return [];

  const openings: Opening[] = [{ at: doorAt, width: 1.4, top: 2.3, arch: true }];
  const windowAt = wallLength * 0.78;
  if (wallLength > 5 && Math.abs(doorAt - windowAt) > 1.6) openings.push({ at: windowAt, width: 1, bottom: 1, top: 2.1 });
  return openings;
}

/** A table under a cloth roof on two poles. */
function marketStall(x: number, z: number, cloth: Look): void {
  const [west, east] = [x - 1.8, x + 1.8];
  const [front, back] = [z - 0.9, z + 1.7];

  for (const pole of [-1.6, 1.6]) level.beam([x + pole, 0, z - 0.8], [x + pole, 2.2, z - 0.8], 0.08, darkTimber);
  level.beam([west, 2.25, z - 0.8], [east, 2.25, z - 0.8], 0.06, darkTimber);

  level.shape(
    [
      [
        [west, 2.25, front],
        [east, 2.25, front],
        [east, 2.8, back],
        [west, 2.8, back],
      ],
      [
        [west, 2.29, front],
        [east, 2.29, front],
        [east, 2.84, back],
        [west, 2.84, back],
      ],
    ],
    cloth,
    true,
  );

  level.block([x - 1.2, 0, z - 0.4], [x + 1.2, 0.85, z + 0.4], timber);
}

function backLaneWalls(): void {
  level.wall([-14, 19], [-14, 24], 0, 3.4, 0.6, brick, [{ at: 2.5, width: 2.2, top: 2.7, arch: true }]);
  level.wall([13, 19.2], [13, 24], 0, 3.4, 0.6, brick, [{ at: 2.3, width: 2.2, top: 2.7, arch: true }]);
}

function waterTower(x: number, z: number): void {
  const legs = [
    [-1, -1],
    [1, -1],
    [1, 1],
    [-1, 1],
  ] as const;

  for (const [legX, legZ] of legs) level.beam([x + legX * 2, 0, z + legZ * 2], [x + legX * 1.5, 6, z + legZ * 1.5], 0.25, iron);
  legs.forEach(([legX, legZ], i) => {
    const [nextX, nextZ] = legs[(i + 1) % legs.length]!;
    level.beam([x + legX * 1.9, 1.2, z + legZ * 1.9], [x + nextX * 1.55, 5.4, z + nextZ * 1.55], 0.1, iron);
  });

  level.round([x, 6, z], 2.7, 0.2, darkTimber);
  level.round([x, 6.2, z], 2.3, 2.8, rustyIron, 16);
}

function crates(): void {
  for (const [x, y, z, size, yaw] of [
    [-22, 0, -14, 1.3, 0.1],
    [-20.6, 0, -14.4, 1.3, -0.2],
    [-21.4, 1.3, -14.2, 1, 0.4],
    [-25, 0, -9.5, 1.3, 0.8],
    [17, 0, -20, 1.3, 0.3],
    [26, 0, -8.5, 1.3, 0.1],
    [26.2, 0, -6.9, 1, 0.5],
    [-26, 0, 9, 1.3, 0.2],
    [25.5, 0, 10.5, 1.3, -0.3],
    [0.5, 0, 10.8, 1.1, 0.2],
  ] as const)
    level.box([x, y, z], [size, size, size], crate, yaw);
}

function drums(): void {
  for (const [x, z] of [
    [-23.6, -18],
    [-22.9, -18.5],
    [18.6, -10.5],
    [19.4, -10.2],
    [-27, 14],
    [26.5, 16],
    [5, 20.6],
  ] as const)
    level.round([x, 0, z], 0.32, 0.95, drum);
}

/** A roof on a brick wall and two posts. */
function goodsShed(): void {
  level.wall([-27, -20], [-19, -20], 0, 2.8, 0.3, brick, [{ at: 4, width: 2, top: 2.3 }]);
  level.block([-27, 2.8, -20.2], [-19, 2.95, -16.6], iron);
  for (const x of [-26.8, -19.2]) level.block([x - 0.1, 0, -16.9], [x + 0.1, 2.8, -16.7], iron);
}

function outerWalls(): void {
  for (const side of [-1, 1]) {
    level.wall([-HALF_LENGTH, HALF_WIDTH * side], [HALF_LENGTH, HALF_WIDTH * side], 0, 4.5, 0.6, brick);
    for (const x of [-HALF_LENGTH, HALF_LENGTH]) {
      level.wall([x, 3 * side], [x, HALF_WIDTH * side], 0, 4.5, 0.6, brick);
      level.block([x - 0.4, -1, 2.6 * side], [x + 0.4, 5.4, 3.4 * side], stone);
    }
  }
}

function trackGates(): void {
  for (const x of [-HALF_LENGTH, HALF_LENGTH]) {
    level.block([x - 0.4, 4.6, -3.4], [x + 0.4, 5.4, 3.4], stone);
    level.block([x - 0.1, -1, -2.6], [x + 0.1, 4.6, 2.6], door);
  }
}

/** Two stacks beside the stairs to the tunnel. */
function looseCrates(): void {
  const side = 0.8;
  for (let i = 0; i < 8; i++) {
    const [x, z] = i % 2 === 0 ? [-4.4, 7.2] : [4.6, 6.6];
    level.place("crate", [x!, (0.5 + Math.floor(i / 2)) * side, z!], i * 0.21);
  }
}

/** Everyone starts looking at the middle of the map. */
function startingPlaces(): void {
  for (const [x, z] of [
    [-10, -18],
    [0, -16],
    [9, -19.5],
    [-24, -12],
    [17, -17.5],
    [-17, -7.5],
    [10, -8],
    [-18.5, 14.5],
    [-9.5, 14.5],
    [-0.5, 16],
    [8.5, 14.5],
    [18, 15],
    [-20, 21],
    [0, 21.5],
    [21, 21],
    [-26, 5.5],
    [26, 5.5],
  ] as const) {
    const insideStation = z < -13.5 && z > -21 && Math.abs(x) < 12;
    // The middle of a standing player, not the feet.
    const height = insideStation ? 1.04 : 0.92;
    level.place("anybody", [x, height, z], Math.atan2(x, z));
  }
}
