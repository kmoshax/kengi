// Qantara Station: our own first map. An old railway station with a sunken track, a tunnel below it, a market on the south side.
// engine/kengi makes it when it is needed. By hand: bun games/shooter/station.ts <out.kengi>
import { Level, look } from "../../engine/scene/authoring/shapes.ts";

const sand = look("soil", 0.62, 0.49, 0.33),
  ballast = look("gravel", 0.36, 0.33, 0.3),
  paving = look("tiles", 0.55, 0.48, 0.38);
const ochre = look("plaster", 0.7, 0.5, 0.29),
  lime = look("plaster", 0.7, 0.66, 0.56),
  blue = look("plaster", 0.27, 0.44, 0.5),
  clay = look("plaster", 0.56, 0.38, 0.26);
const stone = look("concrete", 0.52, 0.47, 0.38),
  brick = look("brick", 0.52, 0.3, 0.2),
  timber = look("planks", 0.36, 0.23, 0.13),
  dark = look("planks", 0.22, 0.14, 0.09);
const iron = look("metal", 0.3, 0.31, 0.32),
  rail = look("metal", 0.42, 0.36, 0.31),
  green = look("planks", 0.17, 0.32, 0.25);
const crate = look("crate", 0.58, 0.42, 0.24),
  door = look("door", 0.2, 0.36, 0.38),
  drum = look("barrel", 0.18, 0.3, 0.42);
const l = new Level();
const W = 30,
  D = 24;

// ---- the ground, with a trench for the track and two holes for the tunnel stairs ----
for (const s of [-1, 1]) {
  l.block([-W, -1.3, 3 * s], [W, 0, 4 * s], stone);
  for (const side of [-1, 1]) l.block([W * side, -0.5, 4 * s], [2 * side, 0, 9.4 * s], paving);
  l.block([-W, -0.5, 9.4 * s], [W, 0, D * s], sand);
  l.stairs([0, -3.6, 4 * s], "z", 4, 18, 0.2, 0.3 * s, stone);
  for (const side of [-1, 1]) {
    l.block([2 * side, -3.6, 4 * s], [2.4 * side, -0.5, 9.4 * s], brick);
    // Low walls around the hole, so nobody falls in by accident.
    l.block([2 * side, 0, 4.2 * s], [2.3 * side, 0.9, 9.4 * s], stone);
  }
  l.block([-2.3, 0, 4 * s], [2.3, 0.9, 4.3 * s], stone);
}
l.block([-W, -1.6, -3], [W, -1.0, 3], ballast);
l.block([-2.4, -4, -9.4], [2.4, -3.6, 9.4], stone);
for (const side of [-1, 1]) l.block([2 * side, -3.6, -4], [2.4 * side, -1.3, 4], brick);
for (const z of [-3.2, 0, 3.2]) l.lamp([0, -1.75, z], 6);

// ---- the track ----
for (const z of [-0.75, 0.75]) l.block([-W, -0.95, z - 0.04], [W, -0.8, z + 0.04], rail);
for (let x = -W + 0.4; x < W; x += 0.75) l.block([x - 0.12, -1, -1.3], [x + 0.12, -0.94, 1.3], dark);
// Ways out of the trench.
for (const [x, s] of [
  [-16, -1],
  [16, 1],
  [-24, 1],
  [24, -1],
] as const)
  l.stairs([x, -1, 1.5 * s], "z", 2, 5, 0.2, 0.3 * s, stone);

/** A goods wagon with its doors open, so it is cover and a way across. */
function wagon(x: number, open: boolean) {
  l.block([x - 4, -0.45, -1.35], [x + 4, -0.2, 1.35], iron);
  for (const w of [-2.9, -2, 2, 2.9])
    for (const z of [-0.75, 0.75]) l.block([x + w - 0.38, -0.95, z - 0.07], [x + w + 0.38, -0.45, z + 0.07], iron);
  l.block([x - 4, -0.2, -1.35], [x + 4, -0.1, 1.35], dark);
  for (const z of [-1.3, 1.3]) l.wall([x - 4, z], [x + 4, z], -0.1, 2.3, 0.1, green, open ? [{ at: 4, width: 2.2, top: 2.1 }] : []);
  for (const e of [-3.95, 3.95]) l.block([x + e - 0.05, -0.1, -1.25], [x + e + 0.05, 2.3, 1.25], green);
  l.column(
    [
      [x - 4.1, -1.5],
      [x + 4.1, -1.5],
      [x + 4.1, 1.5],
      [x - 4.1, 1.5],
    ],
    2.3,
    2.42,
    iron,
  );
}
wagon(-7.5, true);
wagon(1.2, false);
wagon(13, true);

// ---- the station building: two floors, an arcade in front, a roof one can reach ----
const x0 = -12,
  x1 = 12,
  z0 = -21,
  z1 = -14;
l.block([x0 - 0.3, 0, z0 - 0.3], [x1 + 0.3, 0.12, -11.2], paving);
const windows = (y: number) => [2, 6, 18, 22].map(at => ({ at, width: 1.3, bottom: y, top: y + 1.5, arch: true }));
l.wall([x0, z1], [x1, z1], 0.12, 4, 0.4, ochre, [
  ...windows(0.9),
  { at: 10, width: 1.6, top: 2.7, arch: true },
  { at: 14, width: 1.6, top: 2.7, arch: true },
]);
l.wall([x0, z0], [x1, z0], 0.12, 4, 0.4, ochre, [
  { at: 4, width: 1.4, top: 2.4 },
  { at: 12, width: 1.4, bottom: 1, top: 2.4 },
  { at: 20, width: 1.4, top: 2.4 },
]);
for (const x of [x0, x1]) l.wall([x, z0], [x, z1], 0.12, 4, 0.4, ochre, [{ at: 3.5, width: 1.5, top: 2.5, arch: true }]);
l.wall([-4, z0], [-4, z1], 0.12, 4, 0.25, lime, [{ at: 5, width: 1.5, top: 2.4 }]);
l.wall([4, z0], [4, z1], 0.12, 4, 0.25, lime, [{ at: 2, width: 1.5, top: 2.4 }]);
// The upper floor, open above the stairs in the east room.
l.block([x0, 4, z0], [6.2, 4.25, z1], timber);
l.block([6.2, 4, z0], [x1, 4.25, -18.6], timber);
l.block([6.2, 4, -17], [x1, 4.25, z1], timber);
l.stairs([6.2 + 5.4, 0.12, -17.8], "x", 1.5, 18, 0.2294, -0.3, dark);
l.wall(
  [x0, z1],
  [x1, z1],
  4.25,
  7.6,
  0.4,
  ochre,
  [2, 6, 10, 14, 18, 22].map(at => ({ at, width: 1.3, bottom: 0.9, top: 2.4, arch: true })),
);
l.wall(
  [x0, z0],
  [x1, z0],
  4.25,
  7.6,
  0.4,
  ochre,
  [4, 12, 20].map(at => ({ at, width: 1.4, bottom: 1, top: 2.4 })),
);
l.wall([x0, z0], [x0, z1], 4.25, 7.6, 0.4, ochre, [{ at: 3.5, width: 1.3, bottom: 0, top: 2.3 }]);
l.wall([x1, z0], [x1, z1], 4.25, 7.6, 0.4, ochre, [{ at: 3.5, width: 1.3, bottom: 0.9, top: 2.3 }]);
l.wall([-2, z0], [-2, z1], 4.25, 7.6, 0.25, lime, [{ at: 5.2, width: 1.5, top: 2.3 }]);
l.block([x0 - 0.5, 7.6, z0 - 0.5], [x1 + 0.5, 7.9, z1 + 0.5], stone);
// The arcade: a covered walk below, a balcony above it.
l.wall(
  [x0, -11.4],
  [x1, -11.4],
  0.12,
  3.8,
  0.45,
  lime,
  [2, 6, 10, 14, 18, 22].map(at => ({ at, width: 3, top: 3.1, arch: true })),
);
l.block([x0 - 0.2, 3.8, -11.7], [x1 + 0.2, 4.0, -14.2], stone);
l.wall([x0, -11.4], [x1, -11.4], 4, 4.9, 0.25, lime);
// Outside stairs to the balcony, on the west side.
l.stairs([x0 - 6.2, 0, -12.7], "x", 1.8, 20, 0.2, 0.3, stone);
for (const [x, z] of [
  [-8, -17.5],
  [0, -17.5],
  [9, -15.5],
] as const)
  l.lamp([x, 3.6, z], 7);
for (const x of [-10, -2, 6]) l.lamp([x, 3.4, -12.7], 5);
// Benches, a ticket desk, cases.
l.block([-2.6, 0.12, -19.2], [2.6, 1.2, -18.6], timber);
for (const x of [-10, -7]) l.block([x, 0.12, -16], [x + 2, 0.55, -15.4], dark);
l.box([-9.5, 4.25, -19], [1.1, 1.1, 1.1], crate, 0.2);
l.box([2.5, 4.25, -16], [1.1, 1.1, 1.1], crate, -0.4);

// ---- platforms: canopies on iron posts, benches, luggage ----
for (const s of [-1, 1])
  for (const c of [-15, 15]) {
    for (const x of [-6, 0, 6]) l.block([c + x - 0.09, 0, 5.4 * s - 0.09], [c + x + 0.09, 3.2, 5.4 * s + 0.09], iron);
    const [near, far] = [3.4 * s, 7.4 * s];
    l.shape(
      [
        [
          [c - 7, 3.2, near],
          [c + 7, 3.2, near],
          [c + 7, 3.6, far],
          [c - 7, 3.6, far],
        ],
        [
          [c - 7, 3.32, near],
          [c + 7, 3.32, near],
          [c + 7, 3.72, far],
          [c - 7, 3.72, far],
        ],
        [
          [c - 7, 3.2, near],
          [c + 7, 3.2, near],
          [c + 7, 3.32, near],
          [c - 7, 3.32, near],
        ],
        [
          [c - 7, 3.6, far],
          [c + 7, 3.6, far],
          [c + 7, 3.72, far],
          [c - 7, 3.72, far],
        ],
        [
          [c - 7, 3.2, near],
          [c - 7, 3.6, far],
          [c - 7, 3.72, far],
          [c - 7, 3.32, near],
        ],
        [
          [c + 7, 3.2, near],
          [c + 7, 3.6, far],
          [c + 7, 3.72, far],
          [c + 7, 3.32, near],
        ],
      ],
      green,
    );
    l.block([c - 1.2, 0, 6.6 * s], [c + 1.2, 0.45, 7.1 * s], timber);
    l.box([c + 3.4, 0, 6.3 * s], [1, 0.9, 1], crate, 0.3);
    l.box([c - 3.8, 0, 6.7 * s], [0.9, 0.5, 0.6], dark, 0.7);
  }

// ---- the market: small houses with lanes between them ----
function house(
  x: number,
  z: number,
  w: number,
  d: number,
  h: number,
  wall: ReturnType<typeof look>,
  doors: { south?: number; north?: number; east?: number; west?: number },
) {
  const [a, b, n, s] = [x, x + w, z, z + d];
  const cut = (at: number | undefined, far: number) => [
    ...(at === undefined ? [] : [{ at, width: 1.4, top: 2.3, arch: true }]),
    ...(far > 5 && at !== undefined && Math.abs(at - far * 0.78) > 1.6 ? [{ at: far * 0.78, width: 1, bottom: 1, top: 2.1 }] : []),
  ];
  l.wall([a, n], [b, n], 0, h, 0.35, wall, cut(doors.north, w));
  l.wall([a, s], [b, s], 0, h, 0.35, wall, cut(doors.south, w));
  l.wall([a, n], [a, s], 0, h, 0.35, wall, cut(doors.west, d));
  l.wall([b, n], [b, s], 0, h, 0.35, wall, cut(doors.east, d));
  l.block([a - 0.2, h, n - 0.2], [b + 0.2, h + 0.2, s + 0.2], timber);
  for (const [p, q] of [
    [
      [a, n],
      [b, n],
    ],
    [
      [a, s],
      [b, s],
    ],
    [
      [a, n],
      [a, s],
    ],
    [
      [b, n],
      [b, s],
    ],
  ] as const)
    l.wall([...p], [...q], h + 0.2, h + 0.7, 0.3, wall);
  l.lamp([x + w / 2, h - 0.4, z + d / 2], 6);
}
house(-22, 12, 7, 5, 3.2, clay, { north: 2, east: 3 });
house(-12.5, 12, 6, 5, 3.6, blue, { north: 3, south: 2 });
house(-4, 13, 7, 6, 3.3, lime, { north: 3.5, west: 4, east: 2 });
house(5.5, 12, 6, 5, 3.4, clay, { north: 2, south: 4 });
house(14, 12, 8, 6, 3.6, ochre, { north: 4, west: 3, south: 5 });
// Cloth roofs on poles over the lanes.
for (const [x, z, cloth] of [
  [-8, 10.2, look("planks", 0.55, 0.16, 0.12)],
  [8, 10.2, look("planks", 0.7, 0.52, 0.2)],
  [18, 10.2, look("planks", 0.18, 0.34, 0.42)],
  [-18, 10.2, look("planks", 0.62, 0.56, 0.42)],
] as const) {
  for (const dx of [-1.6, 1.6]) l.beam([x + dx, 0, z - 0.8], [x + dx, 2.2, z - 0.8], 0.08, dark);
  l.beam([x - 1.8, 2.25, z - 0.8], [x + 1.8, 2.25, z - 0.8], 0.06, dark);
  l.shape(
    [
      [
        [x - 1.8, 2.25, z - 0.9],
        [x + 1.8, 2.25, z - 0.9],
        [x + 1.8, 2.8, z + 1.7],
        [x - 1.8, 2.8, z + 1.7],
      ],
      [
        [x - 1.8, 2.29, z - 0.9],
        [x + 1.8, 2.29, z - 0.9],
        [x + 1.8, 2.84, z + 1.7],
        [x - 1.8, 2.84, z + 1.7],
      ],
    ],
    cloth,
    true,
  );
  l.block([x - 1.2, 0, z - 0.4], [x + 1.2, 0.85, z + 0.4], timber);
}
// An old wall across the back lane, with arches.
l.wall([-14, 19], [-14, 24], 0, 3.4, 0.6, brick, [{ at: 2.5, width: 2.2, top: 2.7, arch: true }]);
l.wall([13, 19.2], [13, 24], 0, 3.4, 0.6, brick, [{ at: 2.3, width: 2.2, top: 2.7, arch: true }]);

// ---- the water tower and the goods yard ----
const [tx, tz] = [22, -15];
for (const [a, b] of [
  [-1, -1],
  [1, -1],
  [1, 1],
  [-1, 1],
] as const)
  l.beam([tx + a * 2, 0, tz + b * 2], [tx + a * 1.5, 6, tz + b * 1.5], 0.25, iron);
for (const [a, b, c, d] of [
  [-1, -1, 1, -1],
  [1, -1, 1, 1],
  [1, 1, -1, 1],
  [-1, 1, -1, -1],
] as const)
  l.beam([tx + a * 1.9, 1.2, tz + b * 1.9], [tx + c * 1.55, 5.4, tz + d * 1.55], 0.1, iron);
l.round([tx, 6, tz], 2.7, 0.2, dark);
l.round([tx, 6.2, tz], 2.3, 2.8, rail, 16);
for (const [x, y, z, s, yaw] of [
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
  l.box([x, y, z], [s, s, s], crate, yaw);
for (const [x, z] of [
  [-23.6, -18],
  [-22.9, -18.5],
  [18.6, -10.5],
  [19.4, -10.2],
  [-27, 14],
  [26.5, 16],
  [5, 20.6],
] as const)
  l.round([x, 0, z], 0.32, 0.95, drum);
l.wall([-27, -20], [-19, -20], 0, 2.8, 0.3, brick, [{ at: 4, width: 2, top: 2.3 }]);
l.block([-27, 2.8, -20.2], [-19, 2.95, -16.6], iron);
for (const x of [-26.8, -19.2]) l.block([x - 0.1, 0, -16.9], [x + 0.1, 2.8, -16.7], iron);

// ---- the outer walls, and gates the track runs through ----
for (const s of [-1, 1]) {
  l.wall([-W, D * s], [W, D * s], 0, 4.5, 0.6, brick);
  for (const x of [-W, W]) {
    l.wall([x, 3 * s], [x, D * s], 0, 4.5, 0.6, brick);
    l.block([x - 0.4, -1, 2.6 * s], [x + 0.4, 5.4, 3.4 * s], stone);
  }
}
for (const x of [-W, W]) {
  l.block([x - 0.4, 4.6, -3.4], [x + 0.4, 5.4, 3.4], stone);
  l.block([x - 0.1, -1, -2.6], [x + 0.1, 4.6, 2.6], door);
}

// ---- where players start ----
// The middle of a standing player, not the feet.
const face = (x: number, z: number) => Math.atan2(x, z);
(
  [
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
  ] as const
).forEach(([x, z]) => {
  const onPlatform = z < -13.5 && z > -21 && Math.abs(x) < 12;
  l.place([x, onPlatform ? 1.04 : 0.92, z], face(x, z));
});

await l.write(process.argv[2] ?? `${import.meta.dirname}/.made/station.kengi`);
