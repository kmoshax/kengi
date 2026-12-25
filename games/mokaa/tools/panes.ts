// Finds the panes of a window that is only painted: what is dark, and as large as a pane.
export interface Grey {
  width: number;
  height: number;
  values: Uint8Array;
}

/** As a screen shows it, from 0 to 255. */
const DARK = 46;
/** Of the whole picture. */
const SMALLEST = 0.0012;
/** Panes hang together where a dark frame is between them. So many pixels are taken away around each, for each 512 of the picture, and
 * given back after they were told apart. */
const FRAME = 4;
/** Cracks and shadows are dark too, but a pane fills most of the box around it. */
const FILLED = 0.6;
/** All panes together. More is a dark picture, less a few spots. */
const LEAST = 0.015;

/** White where glass is. Nothing when there is none. */
export function panesOf(picture: Grey): Grey | undefined {
  const { width, height, values } = picture;
  const frame = Math.max(1, Math.round((FRAME * Math.max(width, height)) / 512));
  const dark = narrowed({ width, height, values: values.map(value => (value < DARK ? 255 : 0)) }, frame);
  const panes = new Uint8Array(values.length);
  const seen = new Uint8Array(values.length);
  let count = 0;
  for (let start = 0; start < values.length; start++) {
    if (seen[start] || !dark.values[start]) continue;

    const spot = spotAt(dark, seen, start);
    if (spot.pixels.length < SMALLEST * values.length || spot.pixels.length < FILLED * spot.box) continue;
    for (const pixel of spot.pixels) panes[pixel] = 255;
    count += spot.pixels.length;
  }
  return count > LEAST * values.length ? widened({ width, height, values: panes }, frame) : undefined;
}

function narrowed(picture: Grey, by: number): Grey {
  return changed(picture, by, Math.min);
}

function widened(picture: Grey, by: number): Grey {
  return changed(picture, by, Math.max);
}

/** Every pixel becomes the least or the most of those around it, first along and then down. */
function changed({ width, height, values }: Grey, by: number, choose: (...values: number[]) => number): Grey {
  const along = values.map((_, i) => {
    const start = i - (i % width);
    return choose(...values.subarray(Math.max(i - by, start), Math.min(i + by + 1, start + width)));
  });
  const rows = Array.from({ length: 2 * by + 1 }, (_, i) => (i - by) * width);
  const down = along.map((value, i) => choose(...rows.map(row => along[i + row] ?? value)));
  return { width, height, values: down };
}

/** All that is white and hangs together, and how many pixels the box around it has. */
function spotAt({ width, height, values }: Grey, seen: Uint8Array, start: number): { pixels: number[]; box: number } {
  const pixels = [start];
  seen[start] = 1;
  let [left, right, above, below] = [width, 0, height, 0];
  for (const pixel of pixels) {
    const [x, y] = [pixel % width, Math.floor(pixel / width)];
    [left, right, above, below] = [Math.min(left, x), Math.max(right, x), Math.min(above, y), Math.max(below, y)];
    const around = [x > 0 && pixel - 1, x < width - 1 && pixel + 1, y > 0 && pixel - width, y < height - 1 && pixel + width];
    for (const other of around) {
      if (other === false || seen[other] || !values[other]) continue;
      seen[other] = 1;
      pixels.push(other);
    }
  }
  return { pixels, box: (right - left + 1) * (below - above + 1) };
}
