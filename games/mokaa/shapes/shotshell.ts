// What a shotgun is loaded with and throws out: a tube of red paper on a foot of brass.
import { Level, look } from "../../../engine/scene/authoring/shapes.ts";

const brass = look("steel", 0.8, 0.6, 0.28);
const paper = look("plaster", 0.32, 0.045, 0.03);

const shell = new Level();
shell.turned(
  [0, 0, 0.032],
  [0, 0, -1],
  [
    [0, 0],
    [0, 0.0112],
    [0.0015, 0.0112],
    [0.002, 0.0104],
    [0.016, 0.0104],
    [0.0165, 0.0101],
  ],
  brass,
);
shell.turned(
  [0, 0, 0.032],
  [0, 0, -1],
  [
    [0.0165, 0.0101],
    [0.0625, 0.0101],
    [0.0645, 0.0085],
    [0.063, 0.0075],
    [0.063, 0],
  ],
  paper,
);

await shell.write(process.argv[2]!);
