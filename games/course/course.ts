// Everything that gives feet trouble: low stairs up, a platform with an edge, steep stairs down, a slope, a hole, and a narrow lane.
import { Level, look } from "../../engine/scene/authoring/shapes.ts";

const stone = look("concrete", 0.52, 0.47, 0.38);
const tiles = look("tiles", 0.55, 0.48, 0.38);
const level = new Level();

level.block([-30, -1, -12], [30, 0, 12], tiles);
level.stairs([-4, 0, 0], "x", 6, 8, 0.18, 0.3, stone);
level.block([-1.6, 0, -3], [1, 1.44, 3], stone);
level.stairs([2.68, 0, 0], "x", 6, 6, 0.24, -0.28, stone);

const slope = [[-4, 0], [-1, 1.2], [1, 1.2], [4, 0]] as const;
const sideAt = (z: number) => slope.map(([x, y]): [number, number, number] => [x, y, z]);
const [near, far] = [sideAt(6), sideAt(4)];
level.shape([near, far, ...near.map((corner, i) => [corner, near[(i + 1) % 4]!, far[(i + 1) % 4]!, far[i]!])], stone);

level.block([-6, 0, -5], [6, 2.2, -4.8], stone);
level.block([-6, 0, -6], [6, 2.2, -5.8], stone);
level.place("start", [0, 1, 8], 0);

await level.write(process.argv[2]!);
