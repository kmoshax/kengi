// Reads files out of the packs of the original game, which are ZIP files. A later pack replaces what an earlier one had.
import { join } from "node:path";
import { inflateRawSync } from "node:zlib";
import { Glob } from "bun";

interface Entry {
  pack: Blob;
  at: number;
  size: number;
  isDeflated: boolean;
}

const END = 0x06054b50;
const END_SIZE = 22;
const DEFLATED = 8;

export class Packs {
  private readonly entries = new Map<string, Entry>();

  static async open(game: string): Promise<Packs> {
    const packs = new Packs();
    const names = [...new Glob("main*/*.pk3").scanSync(game)].sort();
    for (const name of names) await packs.read(Bun.file(join(game, name)));
    return packs;
  }

  names(): Iterable<string> {
    return this.entries.keys();
  }

  has(name: string): boolean {
    return this.entries.has(plain(name));
  }

  async bytes(name: string): Promise<Uint8Array> {
    const entry = this.entries.get(plain(name));
    if (!entry) throw new Error(`the original game has no ${name}`);

    // Before the bytes stands their name once more, and it may be followed by something else than in the list.
    const head = new DataView(await entry.pack.slice(entry.at, entry.at + 30).arrayBuffer());
    const start = entry.at + 30 + head.getUint16(26, true) + head.getUint16(28, true);
    const bytes = new Uint8Array(await entry.pack.slice(start, start + entry.size).arrayBuffer());
    return entry.isDeflated ? inflateRawSync(bytes) : bytes;
  }

  async text(name: string): Promise<string> {
    return new TextDecoder("latin1").decode(await this.bytes(name));
  }

  /** The list of a ZIP file stands at its end. */
  private async read(pack: Blob): Promise<void> {
    const tail = new DataView(await pack.slice(Math.max(0, pack.size - 0x10000 - END_SIZE)).arrayBuffer());
    let end = tail.byteLength - END_SIZE;
    while (tail.getUint32(end, true) !== END) end--;

    const count = tail.getUint16(end + 10, true);
    const from = tail.getUint32(end + 16, true);
    const list = new DataView(await pack.slice(from, from + tail.getUint32(end + 12, true)).arrayBuffer());
    let at = 0;
    for (let i = 0; i < count; i++) {
      const [nameSize, extra, comment] = [28, 30, 32].map(offset => list.getUint16(at + offset, true)) as [number, number, number];
      const name = new TextDecoder("latin1").decode(new Uint8Array(list.buffer, at + 46, nameSize));
      const isDeflated = list.getUint16(at + 10, true) === DEFLATED;
      this.entries.set(plain(name), { pack, at: list.getUint32(at + 42, true), size: list.getUint32(at + 20, true), isDeflated });
      at += 46 + nameSize + extra + comment;
    }
  }
}

/** The original does not care about capitals or a second slash. */
export function plain(name: string): string {
  return name.toLowerCase().replaceAll(/[\\/]+/g, "/");
}
