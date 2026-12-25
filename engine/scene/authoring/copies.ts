// Things that stand somewhere, each in the file once.
import type { Pack } from "./pack.ts";
import { addLook } from "./shapes.ts";
import type { Frame, Thing } from "./thing.ts";
import { corner } from "./corner.ts";
import { scale } from "./vectors.ts";

export class Copies {
  private frames = new Map<Thing, Frame[]>();

  /** The ways of the frame are longer than 1 for a thing that is larger, and all three as long as each other. */
  stand(thing: Thing, frame: Frame): void {
    this.frames.set(thing, [...(this.frames.get(thing) ?? []), frame]);
  }

  /** Comes after all parts of the map itself. */
  write(pack: Pack): void {
    for (const [thing, frames] of this.frames) {
      const kind = addKind(pack, thing);
      for (const { at, right, up, ahead } of frames) pack.add("copies", { position: at, right, up, back: scale(ahead, -1), kind });
    }
  }
}

function addKind(pack: Pack, thing: Thing): number {
  const firstPart = pack.count("parts");
  for (const { look, corners, indices } of thing.parts) {
    const start = pack.count("vertices");
    for (const { position, normal, uv, dye } of corners) pack.add("vertices", corner(position, normal, [uv[0], -uv[1]], dye));

    const first = pack.count("indices");
    for (const index of indices) pack.add("indices", start + index);
    pack.add("parts", { first, count: indices.length, material: addLook(pack, look) });
  }
  return pack.add("kinds", { name: "", first: firstPart, count: thing.parts.length });
}
