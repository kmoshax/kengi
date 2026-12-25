// What things are made of. The colour is what all of it together looks like from far away.
import { scanned } from "../../../engine/scene/authoring/shapes.ts";

export const PINE = scanned("rough_wood", 0.5, "wood", [0.33, 0.225, 0.125]);
export const OAK = scanned("rough_wood", 0.5, "wood", [0.2, 0.108, 0.054]);
export const OLD_IRON = scanned("rusty_metal_02", 0.5, "metal", [0.075, 0.053, 0.03]);
export const BRASS = scanned("green_metal_rust", 0.4, "metal", [0.27, 0.165, 0.055]);
/** Has light in it. */
export const LIT_GLASS = scanned("lit_bulb", 0.2, "glass");
