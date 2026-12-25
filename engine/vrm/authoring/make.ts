// Makes a .vrm file from a folder with a head and one with a body, and dresses it in what a game says: a module with one Outfit.
//   bun engine/vrm/authoring/make.ts <head> <body> <file.vrm> [outfit.ts]
import { resolve } from "node:path";
import { type Outfit } from "./clothes.ts";
import { personOf } from "./person.ts";
import { ictFaceKit } from "./ict-facekit.ts";
import { readMakeHuman } from "./makehuman.ts";

const [head, body, target, clothes] = process.argv.slice(2);
if (!head || !body || !target) throw new Error("bun engine/vrm/authoring/make.ts <head> <body> <file.vrm> [outfit.ts]");
const outfit: Outfit | undefined = clothes && (await import(resolve(clothes))).default;
await Bun.write(target, personOf(head, ictFaceKit, readMakeHuman(body), outfit));
