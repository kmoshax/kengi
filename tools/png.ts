// Reads PNG pictures of every common kind into rows of red, green, blue, alpha.
import { inflateSync } from "node:zlib";

export interface Picture {
  width: number;
  height: number;
  pixels: Uint8Array;
}

export function readPng(file: Uint8Array): Picture {
  const d = new DataView(file.buffer, file.byteOffset, file.byteLength);
  if (d.getUint32(0) !== 0x89504e47) throw new Error("not a PNG");
  let width = 0,
    height = 0,
    bits = 8,
    kind = 6,
    palette = new Uint8Array(),
    clear = new Uint8Array();
  const data: Uint8Array[] = [];
  for (let at = 8; at < file.length;) {
    const size = d.getUint32(at),
      name = String.fromCharCode(...file.subarray(at + 4, at + 8)),
      body = file.subarray(at + 8, at + 8 + size);
    if (name === "IHDR") {
      [width, height, bits, kind] = [d.getUint32(at + 8), d.getUint32(at + 12), body[8]!, body[9]!];
      if (body[12]) throw new Error("interlaced PNG files are not supported");
    } else if (name === "PLTE") palette = new Uint8Array(body);
    else if (name === "tRNS") clear = new Uint8Array(body);
    else if (name === "IDAT") data.push(body);
    at += size + 12;
  }
  const channels = { 0: 1, 2: 3, 3: 1, 4: 2, 6: 4 }[kind];
  if (!channels || width * height > 8192 * 8192) throw new Error("this PNG is not supported");
  const raw = inflateSync(Buffer.concat(data)),
    step = Math.max(1, (channels * bits) >> 3),
    row = Math.ceil((width * channels * bits) / 8);
  let before = new Uint8Array(row);
  const pixels = new Uint8Array(width * height * 4);
  for (let y = 0; y < height; y++) {
    const filter = raw[y * (row + 1)]!,
      line = new Uint8Array(raw.subarray(y * (row + 1) + 1, (y + 1) * (row + 1)));
    for (let i = 0; i < row; i++) {
      const a = i >= step ? line[i - step]! : 0,
        b = before[i]!,
        c = i >= step ? before[i - step]! : 0;
      let add = 0;
      if (filter === 1) add = a;
      else if (filter === 2) add = b;
      else if (filter === 3) add = (a + b) >> 1;
      else if (filter === 4) {
        const p = a + b - c,
          [pa, pb, pc] = [Math.abs(p - a), Math.abs(p - b), Math.abs(p - c)];
        add = pa <= pb && pa <= pc ? a : pb <= pc ? b : c;
      }
      line[i] = line[i]! + add;
    }
    before = line;
    const get = (i: number) =>
      bits === 8 ? line[i]! : bits === 16 ? line[i * 2]! : (line[(i * bits) >> 3]! >> (8 - bits - ((i * bits) & 7))) & ((1 << bits) - 1);
    const full = kind === 3 || bits >= 8 ? 1 : 255 / ((1 << bits) - 1);
    for (let x = 0; x < width; x++) {
      const o = (y * width + x) * 4,
        i = x * channels;
      if (kind === 3) {
        const n = get(x);
        pixels.set([palette[n * 3]!, palette[n * 3 + 1]!, palette[n * 3 + 2]!, clear[n] ?? 255], o);
      } else if (channels <= 2) {
        const v = get(i) * full;
        pixels.set([v, v, v, channels === 2 ? get(i + 1) : 255], o);
      } else pixels.set([get(i), get(i + 1), get(i + 2), channels === 4 ? get(i + 3) : 255], o);
    }
  }
  return { width, height, pixels };
}
