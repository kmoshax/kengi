// Writes a glTF file with everything in one piece.
import { Bytes } from "../../scene/authoring/bytes.ts";

const kinds = { SCALAR: 1, VEC2: 2, VEC3: 3, VEC4: 4, MAT4: 16 } as const;
type Kind = keyof typeof kinds;
type Numbers = Float32Array | Uint32Array | Uint16Array | Int16Array | Uint8Array | Int8Array;

function componentOf(list: Numbers): number {
  if (list instanceof Float32Array) return 5126;
  if (list instanceof Uint32Array) return 5125;
  if (list instanceof Uint16Array) return 5123;
  if (list instanceof Int16Array) return 5122;
  return list instanceof Uint8Array ? 5121 : 5120;
}

export class Glb {
  private readonly binary = new Bytes();
  private readonly views: object[] = [];
  private readonly accessors: object[] = [];

  /** Gives the number under which the rest of the file knows the list. With `isShare` whole numbers stand for 0 to 1. */
  list(kind: Kind, numbers: Numbers, isShare = false): number {
    return (
      this.accessors.push({
        bufferView: this.view(numbers),
        componentType: componentOf(numbers),
        normalized: isShare,
        count: numbers.length / kinds[kind],
        type: kind,
      }) - 1
    );
  }

  /** A list of moves in which most points stay where they are. Gives nothing when all of them do. No move is longer than 1, and `Steps`
   * says how finely it is written (KHR_mesh_quantization). */
  moves(moves: Float32Array, least: number, Steps: typeof Int16Array | typeof Int8Array): number | undefined {
    const count = moves.length / 3;
    const moved = Array.from({ length: count }, (_, i) => i).filter(i => Math.hypot(...moves.subarray(i * 3, i * 3 + 3)) >= least);
    if (moved.length === 0) return undefined;

    const most = 2 ** (Steps.BYTES_PER_ELEMENT * 8 - 1) - 1;
    const inSteps = (move: number) => Math.round(Math.min(1, Math.max(-1, move)) * most);
    const values = new Steps(moved.flatMap(i => [...moves.subarray(i * 3, i * 3 + 3)].map(inSteps)));
    const places = moved.at(-1)! < 1 << 16 ? new Uint16Array(moved) : new Uint32Array(moved);
    return (
      this.accessors.push({
        componentType: componentOf(values),
        normalized: true,
        count,
        type: "VEC3",
        sparse: {
          count: moved.length,
          indices: { bufferView: this.view(places), componentType: componentOf(places) },
          values: { bufferView: this.view(values) },
        },
      }) - 1
    );
  }

  /** Puts a picture into the file and describes it for `images`. */
  picture(png: Uint8Array): { bufferView: number; mimeType: string } {
    return { bufferView: this.view(png), mimeType: "image/png" };
  }

  done(description: object): Uint8Array {
    const lists = { buffers: [{ byteLength: this.binary.size }], bufferViews: this.views, accessors: this.accessors };
    const json = new TextEncoder().encode(JSON.stringify({ asset: { version: "2.0", generator: "kengi" }, ...lists, ...description }));
    const text = padded(json, 0x20);
    const binary = padded(this.binary.done(), 0);

    const file = new Bytes();
    file.u32(0x46546c67, 2, 12 + 8 + text.length + 8 + binary.length);
    file.u32(text.length, 0x4e4f534a).add(text);
    file.u32(binary.length, 0x004e4942).add(binary);
    return file.done();
  }

  private view(numbers: Numbers): number {
    const begin = this.binary.size;
    this.binary.add(padded(new Uint8Array(numbers.buffer, numbers.byteOffset, numbers.byteLength), 0));
    return this.views.push({ buffer: 0, byteOffset: begin, byteLength: numbers.byteLength }) - 1;
  }
}

/** Everything in the file begins at a multiple of four bytes. */
function padded(bytes: Uint8Array, filling: number): Uint8Array {
  const out = new Uint8Array(Math.ceil(bytes.length / 4) * 4).fill(filling);
  out.set(bytes);
  return out;
}
