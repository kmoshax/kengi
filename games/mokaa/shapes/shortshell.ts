// What pistols throw out: short, straight brass, open and black inside.
import { Level, look } from "../../../engine/scene/authoring/shapes.ts";

const brass = look("steel", 0.8, 0.6, 0.28);
const burnt = look("steel", 0.12, 0.09, 0.06);

const shell = new Level();
shell.turned(
  [0, 0, -0.011],
  [0, 0, 1],
  [
    [0, 0],
    [0, 0.0055],
    [0.0012, 0.0055],
    [0.0014, 0.0047],
    [0.0022, 0.0047],
    [0.003, 0.0055],
    [0.022, 0.0054],
    [0.022, 0.0049],
  ],
  brass,
);
shell.turned(
  [0, 0, -0.011],
  [0, 0, 1],
  [
    [0.022, 0.0049],
    [0.004, 0.0049],
    [0.004, 0],
  ],
  burnt,
);

await shell.write(process.argv[2]!);
