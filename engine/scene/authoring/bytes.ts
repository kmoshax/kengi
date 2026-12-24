/** Bytes that grow while they are written. All numbers are little endian. */
export class Bytes {
  private data = new DataView(new ArrayBuffer(1 << 16));
  size = 0;

  f32(...values: number[]): this {
    for (const value of values) {
      const at = this.reserve(4);
      this.data.setFloat32(at, value, true);
    }
    return this;
  }

  /** Numbers below zero come out as an i32 would. */
  u32(...values: number[]): this {
    for (const value of values) {
      const at = this.reserve(4);
      this.data.setUint32(at, value >>> 0, true);
    }
    return this;
  }

  u8(...values: number[]): this {
    for (const value of values) {
      const at = this.reserve(1);
      this.data.setUint8(at, value);
    }
    return this;
  }

  add(bytes: Uint8Array): this {
    const at = this.reserve(bytes.length);
    new Uint8Array(this.data.buffer).set(bytes, at);
    return this;
  }

  done(): Uint8Array {
    return new Uint8Array(this.data.buffer, 0, this.size);
  }

  /** Makes room at the end and returns where it starts. `data` may be another one afterwards. */
  private reserve(length: number): number {
    const at = this.size;
    this.size += length;
    if (this.size > this.data.byteLength) {
      const bigger = new Uint8Array(Math.max(this.size, this.data.byteLength * 2));
      bigger.set(new Uint8Array(this.data.buffer));
      this.data = new DataView(bigger.buffer);
    }
    return at;
  }
}
