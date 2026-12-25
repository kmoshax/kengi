// Writes a glTF file with everything in one piece.
import { Bytes } from "../../scene/authoring/bytes.ts";

const kinds = { SCALAR: 1, VEC2: 2, VEC3: 3, VEC4: 4, MAT4: 16 } as const;
type Kind = keyof typeof kinds;
type Numbers = Float32Array | Uint32Array | Uint8Array;

const componentOf = (list: Numbers) => (list instanceof Float32Array ? 5126 : list instanceof Uint32Array ? 5125 : 5121);

export class Glb {
  private readonly binary = new Bytes();
  private readonly views: object[] = [];
  private readonly accessors: object[] = [];

  /** Gives the number under which the rest of the file knows the list. Bytes stand for 0 to 1. */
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

  /** A list of moves in which most points stay where they are. Gives nothing when all of them do. */
  moves(moves: Float32Array, least: number): number | undefined {
    const count = moves.length / 3;
    const moved = Array.from({ length: count }, (_, i) => i).filter(i => Math.hypot(...moves.subarray(i * 3, i * 3 + 3)) >= least);
    if (moved.length === 0) return undefined;

    const values = new Float32Array(moved.flatMap(i => [...moves.subarray(i * 3, i * 3 + 3)]));
    return (
      this.accessors.push({
        componentType: 5126,
        count,
        type: "VEC3",
        sparse: {
          count: moved.length,
          indices: { bufferView: this.view(new Uint32Array(moved)), componentType: 5125 },
          values: { bufferView: this.view(values) },
        },
      }) - 1
    );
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
