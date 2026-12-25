// Makes a .vrm file from a folder with a head.
//   bun engine/vrm/authoring/make.ts <folder> <file.vrm>
import { personOf } from "./head.ts";
import { ictFaceKit } from "./ict-facekit.ts";

const [folder, target] = process.argv.slice(2);
if (!folder || !target) throw new Error("bun engine/vrm/authoring/make.ts <folder> <file.vrm>");
await Bun.write(target, personOf(folder, ictFaceKit));
