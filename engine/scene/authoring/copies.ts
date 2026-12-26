// Things that stand somewhere or that the game moves, each in the file once.
import type { Pack } from "./pack.ts";
import { addLook } from "./shapes.ts";
import type { Frame, Thing } from "./thing.ts";
import { corner } from "./corner.ts";
import { dot, scale, subtract, type Vector3 } from "./vectors.ts";

/** What the game moves itself. Its frame is at the middle of its ground. */
export interface Loose {
  /** By which the game finds it. */
  name: string;
  thing: Thing;
  frame: Frame;
  size: Vector3;
  /** What it turns around. */
  hinge: Vector3;
  stuff: string;
}

export class Copies {
  private frames = new Map<Thing, Frame[]>();
  private loose: Loose[] = [];

  /** The ways of the frame are longer than 1 for a thing that is larger, and all three as long as each other. */
  stand(thing: Thing, frame: Frame): void {
    this.frames.set(thing, [...(this.frames.get(thing) ?? []), frame]);
  }

  /** Only for frames that are upright. */
  loosen(loose: Loose): void {
    this.loose.push(loose);
  }

  /** Comes after all parts of the map itself. */
  write(pack: Pack): void {
    const kinds = new Map<Thing, number>();
    const kindOf = (thing: Thing) => {
      if (!kinds.has(thing)) kinds.set(thing, addKind(pack, thing));
      return kinds.get(thing)!;
    };

    for (const [thing, frames] of this.frames) {
      const kind = kindOf(thing);
      for (const { at, right, up, ahead } of frames) pack.add("copies", { position: at, right, up, back: scale(ahead, -1), kind });
    }
    for (const { name, thing, frame, size, hinge, stuff } of this.loose) {
      const position: Vector3 = [frame.at[0], frame.at[1] + size[1] / 2, frame.at[2]];
      const away = subtract(hinge, position);
      pack.add("loose", {
        name,
        position,
        yaw: yawOf(frame.ahead),
        size,
        hinge: [dot(away, frame.right), dot(away, frame.up), dot(away, frame.ahead)],
        kind: kindOf(thing),
        stuff,
      });
    }
  }
}

/** Yaw 0 looks along -z, and more of it to the left. */
export function yawOf(ahead: Vector3): number {
  return Math.atan2(-ahead[0], -ahead[2]);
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
