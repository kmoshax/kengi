// The grenade of the axis: a can of steel on a long handle of wood.
import { Level, look } from "../../../engine/scene/authoring/shapes.ts";

const grey = look("metal", 0.07, 0.078, 0.066);
const wood = look("planks", 0.36, 0.23, 0.12);
const steel = look("steel", 0.3, 0.29, 0.27);

const grenade = new Level();
grenade.turned(
  [0, 0, -0.03],
  [0, 0, -1],
  [
    [0, 0],
    [0, 0.031],
    [0.002, 0.033],
    [0.006, 0.033],
    [0.007, 0.0315],
    [0.07, 0.0315],
    [0.071, 0.033],
    [0.075, 0.033],
    [0.078, 0.03],
    [0.078, 0],
  ],
  grey,
);
grenade.turned(
  [0, 0, -0.03],
  [0, 0, 1],
  [
    [0, 0.018],
    [0.012, 0.0165],
    [0.02, 0.0125],
  ],
  grey,
);
grenade.turned(
  [0, 0, -0.012],
  [0, 0, 1],
  [
    [0, 0.0125],
    [0.06, 0.0115],
    [0.13, 0.0122],
    [0.2, 0.0142],
  ],
  wood,
);
grenade.turned(
  [0, 0, 0.188],
  [0, 0, 1],
  [
    [0, 0.0148],
    [0.018, 0.0148],
    [0.021, 0.013],
    [0.021, 0],
  ],
  steel,
);

await grenade.write(process.argv[2]!);
