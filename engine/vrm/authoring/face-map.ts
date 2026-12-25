// A picture that lies over a face like all its pictures and says, for each place, how thick a beard grows there (red) and how deep age
// folds the skin (green). It is drawn between the marks of the face, so it fits every kit that has them.
import { deflateSync } from "node:zlib";
import { type Vector2 } from "../../scene/authoring/vectors.ts";
import { insideOf, smooth, type Marks } from "./regions.ts";

const size = 512;

/** A line in the skin: through which places, how wide, and how deep in its middle. */
interface Fold {
  line: Vector2[];
  wide: number;
  deep: number;
}

export function faceMap({ on }: Marks): Uint8Array {
  const wide = apart(on[0]!, on[16]!);
  const across = scaled(minus(on[16]!, on[0]!), 1 / wide);
  const up = scaled(minus(on[27]!, on[30]!), 1 / apart(on[27]!, on[30]!));
  /** So much of the width of the face to its side and up from a mark. */
  const from = (mark: number, aside: number, above: number): Vector2 =>
    plus(on[mark]!, plus(scaled(across, aside * wide), scaled(up, above * wide)));

  const beard = beardOf(from);
  const lips = [48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 58, 59].map(mark => on[mark]!);
  const folds = foldsOf(from).map(fold => ({ ...fold, line: rounded(fold.line), wide: fold.wide * wide }));

  const pixels = new Uint8Array(size * size * 3);
  for (let y = 0; y < size; y++) {
    for (let x = 0; x < size; x++) {
      const at: Vector2 = [(x + 0.5) / size, (y + 0.5) / size];
      const grows = smooth(-0.015 * wide, 0.035 * wide, insideOf(at, beard)) * smooth(-0.004 * wide, -0.022 * wide, insideOf(at, lips));
      const deep = folds.reduce((most, fold) => Math.max(most, depthIn(fold, at)), 0);
      pixels.set([Math.round(grows * 255), Math.round(deep * 255), 0], (y * size + x) * 3);
    }
  }
  return png(pixels);
}

type From = (mark: number, aside: number, above: number) => Vector2;

/** Along the jaw from ear to ear, back over the cheeks, and up to the nose. */
function beardOf(from: From): Vector2[] {
  return [
    from(1, 0.0, 0.05),
    from(2, -0.06, 0),
    from(4, -0.08, -0.08),
    from(6, -0.05, -0.16),
    from(8, 0, -0.2),
    from(10, 0.05, -0.16),
    from(12, 0.08, -0.08),
    from(14, 0.06, 0),
    from(15, 0.0, 0.05),
    from(14, -0.07, 0.02),
    from(13, -0.12, 0.05),
    from(54, 0.09, 0.05),
    from(35, 0.035, -0.02),
    from(33, 0, -0.015),
    from(31, -0.035, -0.02),
    from(48, -0.09, 0.05),
    from(3, 0.12, 0.05),
    from(2, 0.07, 0.02),
  ];
}

function foldsOf(from: From): Fold[] {
  const forehead = [0.1, 0.165, 0.23].map((above, i): Fold => ({
    line: [
      from(18, 0, above - 0.02),
      from(20, 0, above + 0.01),
      from(27, 0, above + 0.065),
      from(23, 0, above + 0.015),
      from(25, 0, above - 0.02),
    ],
    wide: 0.012,
    deep: 0.6 - i * 0.12,
  }));
  const eachSide = (
    [
      { sign: -1, nose: 31, mouth: 48, eye: 36, inner: 39, low: 41, brow: 21 },
      { sign: 1, nose: 35, mouth: 54, eye: 45, inner: 42, low: 46, brow: 22 },
    ] as const
  ).flatMap(({ sign, nose, mouth, eye, inner, low, brow }): Fold[] => [
    // From the nose around the mouth, and from its corner down.
    {
      line: [
        from(nose, sign * 0.03, 0.03),
        from(nose, sign * 0.075, -0.03),
        from(mouth, sign * 0.06, 0.03),
        from(mouth, sign * 0.06, -0.04),
      ],
      wide: 0.02,
      deep: 1,
    },
    { line: [from(mouth, sign * 0.015, -0.01), from(mouth, sign * 0.03, -0.06), from(mouth, sign * 0.03, -0.1)], wide: 0.014, deep: 0.55 },
    // Beside and under the eyes.
    ...[0.05, 0.005, -0.04].map((above): Fold => ({
      line: [from(eye, sign * 0.035, above * 0.4), from(eye, sign * 0.075, above * 0.9), from(eye, sign * 0.115, above * 1.6)],
      wide: 0.008,
      deep: 0.6,
    })),
    { line: [from(inner, 0, -0.03), from(low, 0, -0.055), from(eye, -sign * 0.01, -0.045)], wide: 0.014, deep: 0.65 },
    { line: [from(brow, sign * 0.01, 0.045), from(brow, 0, 0), from(brow, sign * 0.005, -0.03)], wide: 0.01, deep: 0.6 },
  ]);
  return [...forehead, ...eachSide];
}

function depthIn({ line, wide, deep }: Fold, at: Vector2): number {
  let nearest = Infinity;
  let part = 0;
  for (let i = 0; i + 1 < line.length; i++) {
    const [a, b] = [line[i]!, line[i + 1]!];
    const way = minus(b, a);
    const along = Math.min(1, Math.max(0, times(minus(at, a), way) / Math.max(times(way, way), 1e-12)));
    const far = apart(at, plus(a, scaled(way, along)));
    if (far >= nearest) continue;
    nearest = far;
    part = (i + along) / (line.length - 1);
  }
  const ends = smooth(0, 0.25, part) * smooth(1, 0.75, part);
  return deep * ends * Math.exp(-((nearest / wide) ** 2) * 2);
}

/** Through all places, softly (Catmull and Rom, 1974). */
function rounded(line: Vector2[]): Vector2[] {
  const steps = 8;
  return Array.from({ length: (line.length - 1) * steps + 1 }, (_, i) => {
    const first = Math.min(Math.floor(i / steps), line.length - 2);
    const t = i / steps - first;
    const [b, c] = [line[first]!, line[first + 1]!];
    const [a, d] = [line[first - 1] ?? b, line[first + 2] ?? c];
    return [0, 1].map(
      k => b[k]! + 0.5 * t * (c[k]! - a[k]! + t * (2 * a[k]! - 5 * b[k]! + 4 * c[k]! - d[k]! + t * (3 * (b[k]! - c[k]!) + d[k]! - a[k]!))),
    ) as Vector2;
  });
}

const plus = (a: Vector2, b: Vector2): Vector2 => [a[0] + b[0], a[1] + b[1]];
const minus = (a: Vector2, b: Vector2): Vector2 => [a[0] - b[0], a[1] - b[1]];
const scaled = (a: Vector2, by: number): Vector2 => [a[0] * by, a[1] * by];
const times = (a: Vector2, b: Vector2): number => a[0] * b[0] + a[1] * b[1];
const apart = (a: Vector2, b: Vector2): number => Math.hypot(a[0] - b[0], a[1] - b[1]);

/** Three bytes for each pixel, from the top down. */
function png(pixels: Uint8Array): Uint8Array {
  const wide = size * 3;
  const rows = Buffer.alloc(size * (wide + 1));
  for (let y = 0; y < size; y++) rows.set(pixels.subarray(y * wide, (y + 1) * wide), y * (wide + 1) + 1);

  const chunk = (name: string, content: Uint8Array) => {
    const named = Buffer.concat([Buffer.from(name), content]);
    const [length, sum] = [Buffer.alloc(4), Buffer.alloc(4)];
    length.writeUInt32BE(content.length);
    sum.writeUInt32BE(Bun.hash.crc32(named));
    return Buffer.concat([length, named, sum]);
  };
  const head = Buffer.alloc(13);
  head.writeUInt32BE(size, 0);
  head.writeUInt32BE(size, 4);
  head.set([8, 2, 0, 0, 0], 8);
  const begin = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
  return Buffer.concat([begin, chunk("IHDR", head), chunk("IDAT", deflateSync(rows)), chunk("IEND", Buffer.alloc(0))]);
}
