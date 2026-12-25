// What things are made of. The colour is what all of it together looks like from far away.
import { scanned, type Look } from "../../../engine/scene/authoring/shapes.ts";

export const PINE = scanned("rough_wood", 0.5, "wood", [0.34, 0.205, 0.1]);
/** It has been in the rain for some years. */
export const GREY_PINE = scanned("rough_wood", 0.5, "wood", [0.235, 0.19, 0.14]);
export const STAINED_PINE = scanned("rough_wood", 0.5, "wood", [0.2, 0.115, 0.055]);
export const CREAM_PAINT = scanned("rough_wood", 0.6, "wood", [0.6, 0.5, 0.35]);
export const RED_PAINT = scanned("rough_wood", 0.6, "wood", [0.3, 0.115, 0.065]);
export const GREEN_PAINT = scanned("rough_wood", 0.6, "wood", [0.075, 0.095, 0.075]);
/** Years of sun have taken most of its red. */
export const FADED_PAINT = scanned("rough_wood", 0.6, "wood", [0.36, 0.25, 0.19]);
export const OAK = scanned("rough_wood", 0.5, "wood", [0.2, 0.108, 0.054]);
export const WALNUT = scanned("wood_table_001", 1.2, "wood", [0.055, 0.027, 0.0155]);
/** Waxed, for rooms. */
export const WAXED_OAK = scanned("wood_table_001", 1.2, "wood", [0.115, 0.062, 0.034]);
export const LINEN = scanned("rough_linen", 0.27, "cloth", [0.42, 0.385, 0.31]);
export const SACKING = scanned("rough_linen", 0.27, "cloth", [0.27, 0.22, 0.14]);
export const RUBBER: Look = { kind: "plaster", tint: [0.02, 0.02, 0.021], stuff: "cloth" };
export const CANVAS = scanned("rough_linen", 0.27, "cloth", [0.2, 0.185, 0.12]);
export const GREY_WOOL = scanned("poly_wool_herringbone", 0.35, "cloth", [0.12, 0.115, 0.1]);
export const RED_WOOL = scanned("poly_wool_herringbone", 0.35, "cloth", [0.11, 0.026, 0.02]);
export const LEATHER = scanned("brown_leather", 0.6, "cloth", [0.13, 0.055, 0.025]);
export const OLD_IRON = scanned("rusty_metal_02", 0.5, "metal", [0.075, 0.053, 0.03]);
export const BRASS = scanned("green_metal_rust", 0.4, "metal", [0.27, 0.165, 0.055]);
export const BLACK_IRON = scanned("rusty_metal_02", 0.7, "metal", [0.03, 0.026, 0.021]);
export const GREY_STEEL = scanned("green_metal_rust", 1, "metal", [0.15, 0.128, 0.112]);
export const FIELD_STEEL = scanned("green_metal_rust", 1, "metal", [0.085, 0.095, 0.065]);
export const GREEN_ENAMEL = scanned("green_metal_rust", 1, "metal", [0.045, 0.075, 0.045]);
export const ENAMEL = scanned("green_metal_rust", 1, "metal", [0.7, 0.68, 0.6]);
export const WHITE_PAINT: Look = { kind: "plaster", tint: [0.62, 0.6, 0.55], stuff: "wood" };

/** With light behind it, as bright as this. */
export const LIT_GLASS: Look = { kind: "lamp", tint: [7, 4.6, 2.1], stuff: "glass" };
export const MILK_GLASS: Look = { kind: "lamp", tint: [2.2, 1.6, 0.85], stuff: "glass" };
export const RED_SIGNAL: Look = { kind: "lamp", tint: [5, 0.32, 0.14], stuff: "glass" };
export const GREEN_SIGNAL: Look = { kind: "lamp", tint: [0.4, 3.6, 0.8], stuff: "glass" };
/** Cloth with a bulb behind it. */
export const SHADE: Look = { kind: "lamp", tint: [1.5, 0.95, 0.42], stuff: "cloth" };
export const WAX: Look = { kind: "plaster", tint: [0.66, 0.6, 0.45], stuff: "wood" };
/** What one sees of the room behind a window. */
export const DARK_ROOM: Look = { kind: "pane", tint: [0.035, 0.036, 0.034], stuff: "glass" };
export const CURTAINS: Look = { kind: "pane", tint: [0.3, 0.27, 0.23], stuff: "glass" };
export const STRAW_BLIND: Look = { kind: "pane", tint: [0.26, 0.21, 0.13], stuff: "glass" };
export const FROSTED: Look = { kind: "pane", tint: [0.23, 0.27, 0.28], stuff: "glass" };
export const BLUE_PAINT = scanned("rough_wood", 0.6, "wood", [0.27, 0.37, 0.36]);
export const WHITEWASH = scanned("rough_wood", 0.6, "wood", [0.62, 0.6, 0.55]);
