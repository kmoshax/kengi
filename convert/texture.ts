// Makes pictures ready for the GPU: smaller copies for far away, packed to a quarter of their size (BC7, mode 6).
import type { Picture } from "./png.ts";

/** Half the size. Colours are averaged by how solid they are, so clear edges do not turn dark. */
export function half(p: Picture): Picture {
  const width = Math.max(1, p.width >> 1),
    height = Math.max(1, p.height >> 1),
    pixels = new Uint8Array(width * height * 4);
  for (let y = 0; y < height; y++)
    for (let x = 0; x < width; x++) {
      let r = 0,
        g = 0,
        b = 0,
        a = 0;
      for (let k = 0; k < 4; k++) {
        const i = (Math.min(p.height - 1, y * 2 + (k >> 1)) * p.width + Math.min(p.width - 1, x * 2 + (k & 1))) * 4,
          w = p.pixels[i + 3]! + 0.01;
        r += p.pixels[i]! * w;
        g += p.pixels[i + 1]! * w;
        b += p.pixels[i + 2]! * w;
        a += w;
      }
      const o = (y * width + x) * 4;
      pixels[o] = r / a + 0.5;
      pixels[o + 1] = g / a + 0.5;
      pixels[o + 2] = b / a + 0.5;
      pixels[o + 3] = a / 4 + 0.49;
    }
  return { width, height, pixels };
}

const WEIGHTS = [0, 4, 9, 13, 17, 21, 26, 30, 34, 38, 43, 47, 51, 55, 60, 64];
const block = new Float64Array(64),
  ends = [new Float64Array(4), new Float64Array(4)] as const;

/** One 4 by 4 square: a line through its colours, and how far along it each pixel is. */
function pack(out: DataView, at: number): void {
  const mean = [0, 0, 0, 0];
  for (let i = 0; i < 64; i++) mean[i & 3]! += block[i]! / 16;
  // The direction in which the colours differ most.
  let axis = [0, 0, 0, 0],
    widest = -1;
  for (let i = 0; i < 16; i++) {
    const d = [0, 1, 2, 3].map(k => block[i * 4 + k]! - mean[k]!),
      far = d[0]! ** 2 + d[1]! ** 2 + d[2]! ** 2 + d[3]! ** 2;
    if (far > widest) {
      widest = far;
      axis = d;
    }
  }
  for (let turn = 0; turn < 3 && widest > 0; turn++) {
    const next = [0, 0, 0, 0];
    for (let i = 0; i < 16; i++) {
      let t = 0;
      for (let k = 0; k < 4; k++) t += (block[i * 4 + k]! - mean[k]!) * axis[k]!;
      for (let k = 0; k < 4; k++) next[k]! += (block[i * 4 + k]! - mean[k]!) * t;
    }
    const size = Math.hypot(...next) || 1;
    axis = next.map(v => v / size);
  }
  let low = 0,
    high = 0;
  if (widest > 0)
    for (let i = 0; i < 16; i++) {
      let t = 0;
      for (let k = 0; k < 4; k++) t += (block[i * 4 + k]! - mean[k]!) * axis[k]!;
      low = Math.min(low, t);
      high = Math.max(high, t);
    }
  const q: number[][] = [],
    p: number[] = [];
  [low, high].forEach((t, e) => {
    const want = mean.map((m, k) => Math.max(0, Math.min(255, m + axis[k]! * t)));
    // The lowest bit is shared by all four parts.
    const tries = [0, 1].map(bit => {
      const v = want.map(w => Math.max(0, Math.min(127, Math.round((w - bit) / 2))));
      return { v, bit, miss: v.reduce((s, x, k) => s + Math.abs(x * 2 + bit - want[k]!), 0) };
    });
    const best = tries[0]!.miss <= tries[1]!.miss ? tries[0]! : tries[1]!;
    q.push(best.v);
    p.push(best.bit);
    best.v.forEach((x, k) => {
      ends[e as 0 | 1][k] = x * 2 + best.bit;
    });
  });
  const span = [0, 1, 2, 3].map(k => ends[1][k]! - ends[0][k]!),
    size = span.reduce((s, x) => s + x * x, 0) || 1;
  const steps: number[] = [];
  for (let i = 0; i < 16; i++) {
    let t = 0;
    for (let k = 0; k < 4; k++) t += (block[i * 4 + k]! - ends[0][k]!) * span[k]!;
    steps.push(Math.max(0, Math.min(15, Math.round((t / size) * 15))));
  }
  // The first index has only 3 bits, so its line may have to run the other way.
  if (steps[0]! > 7) {
    q.reverse();
    p.reverse();
    for (let i = 0; i < 16; i++) steps[i] = 15 - steps[i]!;
  }
  words.fill(0);
  used = 0;
  put(64, 7);
  for (let k = 0; k < 4; k++) {
    put(q[0]![k]!, 7);
    put(q[1]![k]!, 7);
  }
  put(p[0]!, 1);
  put(p[1]!, 1);
  for (let i = 0; i < 16; i++) put(steps[i]!, i ? 4 : 3);
  for (let i = 0; i < 4; i++) out.setUint32(at + i * 4, words[i]!, true);
}
const words = new Uint32Array(4);
let used = 0;
/** Adds the lowest `n` bits of `v` to the 128 bits of a square. */
function put(v: number, n: number): void {
  const word = used >> 5,
    bit = used & 31;
  words[word]! |= v << bit;
  if (bit + n > 32) words[word + 1]! |= v >>> (32 - bit);
  used += n;
}

export function bc7(p: Picture): Uint8Array {
  const w = Math.ceil(p.width / 4),
    h = Math.ceil(p.height / 4),
    out = new DataView(new ArrayBuffer(w * h * 16));
  for (let y = 0; y < h; y++)
    for (let x = 0; x < w; x++) {
      for (let i = 0; i < 16; i++) {
        const from = (Math.min(p.height - 1, y * 4 + (i >> 2)) * p.width + Math.min(p.width - 1, x * 4 + (i & 3))) * 4;
        for (let k = 0; k < 4; k++) block[i * 4 + k] = p.pixels[from + k]!;
      }
      pack(out, (y * w + x) * 16);
    }
  return new Uint8Array(out.buffer);
}

/** For checking: what the GPU will make of a packed picture. */
export function unpack(data: Uint8Array, width: number, height: number): Uint8Array {
  const d = new DataView(data.buffer, data.byteOffset),
    out = new Uint8Array(width * height * 4),
    w = Math.ceil(width / 4);
  for (let b = 0; b < data.length / 16; b++) {
    let bits = d.getBigUint64(b * 16, true) | (d.getBigUint64(b * 16 + 8, true) << 64n);
    const take = (n: number) => {
      const v = Number(bits & ((1n << BigInt(n)) - 1n));
      bits >>= BigInt(n);
      return v;
    };
    take(7);
    const e: number[][] = [[], []];
    for (let k = 0; k < 4; k++) {
      e[0]!.push(take(7) * 2);
      e[1]!.push(take(7) * 2);
    }
    const [p0, p1] = [take(1), take(1)];
    for (let i = 0; i < 16; i++) {
      const t = WEIGHTS[take(i ? 4 : 3)]!,
        x = (b % w) * 4 + (i & 3),
        y = Math.floor(b / w) * 4 + (i >> 2);
      if (x < width && y < height)
        for (let k = 0; k < 4; k++) out[(y * width + x) * 4 + k] = ((64 - t) * (e[0]![k]! + p0) + t * (e[1]![k]! + p1) + 32) >> 6;
    }
  }
  return out;
}
