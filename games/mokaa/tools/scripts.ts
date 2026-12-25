// The .shader files of the original: which picture a surface shows, and what it is made of.
import { MADE_OF_WORDS } from "./materials.ts";
import { plain, type Packs } from "./packs.ts";

export interface Script {
  /** Mirrored surroundings are not it. */
  picture: string | undefined;
  /** It adds light to what is behind it: the glow around a lamp, a ray of light. */
  onlyShines: boolean;
  flags: number;
  /** What the clear parts of its picture are: nothing, a pane that mirrors and hides what is behind it, or a pane to look through. */
  clear?: "hole" | "mirror" | "pane";
  /** A picture of the light that comes out of it. */
  glow?: string;
}

/** What is drawn over each other to make the surface. */
interface Layer {
  picture: string | undefined;
  isMirrored: boolean;
  shines: boolean;
  blends: boolean;
  isCut: boolean;
}

const BLENDS = new Set(["blend", "gl_src_alpha gl_one_minus_src_alpha"]);
const ADDS_LIGHT = new Set(["add", "gl_one gl_one", "gl_src_alpha gl_one"]);

/** By the name of the surface, which stands outside of all brackets. Its own words are inside of one, those of a layer inside of two. */
export async function readScripts(packs: Packs): Promise<Map<string, Script>> {
  const scripts = new Map<string, Script>();
  for (const file of packs.names()) {
    if (!/^scripts\/[^/]*\.shader$/.test(file)) continue;

    let depth = 0;
    let name = "";
    let flags = 0;
    let layers: Layer[] = [];
    for (const words of wordsOf(await packs.text(file))) {
      const [first = "", ...rest] = words;
      if (first === "{") {
        depth++;
        if (depth === 2) layers.push({ picture: undefined, isMirrored: false, shines: false, blends: false, isCut: false });
      } else if (first === "}") {
        depth--;
        if (depth === 0) {
          scripts.set(name, scriptOf(layers, flags));
          flags = 0;
          layers = [];
        }
      } else if (depth === 0) {
        name = first;
      } else if (depth === 1 && first === "surfaceparm") {
        flags |= MADE_OF_WORDS[rest[0]!] ?? 0;
      } else if (depth === 2) {
        readLayer(layers.at(-1)!, first, rest);
      }
    }
  }
  return scripts;
}

/** Line by line, and each bracket on a line of its own. */
function wordsOf(text: string): string[][] {
  return text
    .replaceAll(/\/\/.*/g, "")
    .replaceAll(/[{}]/g, "\n$&\n")
    .split("\n")
    .map(line => plain(line).trim().split(/\s+/))
    .filter(([first]) => first);
}

function readLayer(layer: Layer, word: string, rest: string[]): void {
  if ((word === "map" || word === "clampmap") && !rest[0]?.startsWith("$")) layer.picture ??= rest[0];
  if (word === "animmap") layer.picture ??= rest[1];
  if (word === "tcgen" && rest[0] === "environment") layer.isMirrored = true;
  if (word === "blendfunc") {
    layer.shines = ADDS_LIGHT.has(rest.join(" "));
    layer.blends = BLENDS.has(rest.join(" "));
  }
  if (word === "alphafunc") layer.isCut = true;
}

function scriptOf(layers: Layer[], flags: number): Script {
  const shown = layers.filter(layer => layer.picture && !layer.isMirrored);
  return {
    picture: shown[0]?.picture,
    onlyShines: shown.length > 0 && shown.every(layer => layer.shines),
    flags,
    clear: clearPartsOf(layers, shown[0]),
    glow: shown.slice(1).find(layer => layer.shines)?.picture,
  };
}

function clearPartsOf(layers: Layer[], shown: Layer | undefined): Script["clear"] {
  if (!shown?.isCut && !shown?.blends) return undefined;

  const mirrored = layers.find(layer => layer.isMirrored);
  if (!mirrored) return "hole";
  return mirrored === layers[0] && !mirrored.blends ? "mirror" : "pane";
}
