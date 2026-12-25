// How to read ICT-FaceKit (MIT, USC Institute for Creative Technologies). The numbers are those of its README.
import { type Kit } from "./head.ts";

const sides = { L: "Left", R: "Right" } as const;

/** `mouthSmile_L.obj` is `mouthSmileLeft`, as ARKit calls it. */
function shapeName(file: string): string | undefined {
  const name = file.replace(/\.obj$/, "");
  if (!file.endsWith(".obj") || /^(generic|identity|Pupil)/.test(name)) return undefined;
  return name.replace(/_([LR])$/, (_, side: "L" | "R") => sides[side]);
}

export const ictFaceKit: Kit = {
  folder: "FaceXModel",
  rest: "generic_neutral_mesh.obj",
  shapeName,
  // The upper lid then hangs 3.7 mm above the middle of the pupil, and the lower one 5.3 below, as in most people (3.5 and 5.2).
  relaxed: { eyeBlink: 0.04, eyeSquint: 0.45 },
  /** It holds a hundred, but the first ones are where people differ most. */
  people: Array.from({ length: 24 }, (_, i) => `identity${String(i).padStart(3, "0")}.obj`),
  metre: 100,
  origin: [0, 1.555, -0.02],
  parts: [
    { tissue: "skin", polygons: [0, 11143] },
    { tissue: "gums", polygons: [11144, 13225] },
    { tissue: "skin", polygons: [13226, 14033] },
    { tissue: "gums", polygons: [14034, 17005] },
    { tissue: "teeth", polygons: [17006, 21495] },
    { tissue: "eye", polygons: [21496, 22295] },
    { tissue: "eye", polygons: [23094, 23893] },
    { tissue: "tears", polygons: [24692, 25017] },
    { tissue: "lids", polygons: [25048, 25303] },
  ],
  lashes: [25304, 26383],
  eyes: { left: [21451, 22220], right: [23021, 23790] },
  landmarks: [
    1225, 1888, 1052, 367, 1719, 1722, 2199, 1447, 966, 3661, 4390, 3927, 3924, 2608, 3272, 4088, 3443, 268, 493, 1914, 2044, 1401, 3615,
    4240, 4114, 2734, 2509, 978, 4527, 4942, 4857, 1140, 2075, 1147, 4269, 3360, 1507, 1542, 1537, 1528, 1518, 1511, 3742, 3751, 3756, 3721,
    3725, 3732, 5708, 5695, 2081, 0, 4275, 6200, 6213, 6346, 6461, 5518, 5957, 5841, 5702, 5711, 5533, 6216, 6207, 6470, 5517, 5966,
  ],
};
