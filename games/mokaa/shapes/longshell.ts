// What a rifle throws out: brass that gets narrow where the bullet was, open and black inside.
import { Level, look } from "../../../engine/scene/authoring/shapes.ts";

const brass = look("steel", 0.8, 0.6, 0.28);
const burnt = look("steel", 0.12, 0.09, 0.06);

const shell = new Level();
shell.turned(
  [0, 0, -0.03],
  [0, 0, 1],
  [
    [0, 0],
    [0, 0.006],
    [0.0012, 0.006],
    [0.0014, 0.0052],
    [0.0023, 0.0052],
    [0.0032, 0.006],
    [0.0495, 0.0056],
    [0.054, 0.0043],
    [0.061, 0.0043],
    [0.061, 0.0038],
  ],
  brass,
);
shell.turned(
  [0, 0, -0.03],
  [0, 0, 1],
  [
    [0.061, 0.0038],
    [0.045, 0.0038],
    [0.045, 0],
  ],
  burnt,
);

await shell.write(process.argv[2]!);
