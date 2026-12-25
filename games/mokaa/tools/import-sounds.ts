#!/usr/bin/env bun
// Takes the recordings that mokaa can use out of the original game:
//   bun games/mokaa/tools/import-sounds.ts <game folder> local/sounds
// The game finds them through a link: ln -s ../../local/sounds games/mokaa/sounds
// They stay on this machine, and the game also runs without them.
import { mkdirSync } from "node:fs";
import { join } from "node:path";
import { Packs, plain } from "./packs.ts";

const [game, output] = process.argv.slice(2);
if (!game || !output) {
  console.error("bun games/mokaa/tools/import-sounds.ts <game folder> <out folder>");
  process.exit(2);
}

/** More of the same thing are not used by the engine. */
const MOST = 6;

/** Our names, and what each is called there. */
const RECORDINGS: Record<string, RegExp> = {
  garand: /weapons\/fire\/m1garandfire\da/,
  thompson: /weapons\/fire\/thompsonfire1/,
  bar: /weapons\/fire\/barfire2/,
  colt: /weapons\/fire\/colt45fire1/,
  springfield: /weapons\/fire\/springfieldfire\d/,
  kar98: /weapons\/fire\/mauser98fire1/,
  kar98sniper: /weapons\/fire\/mauser98sniperfire1/,
  mp40: /weapons\/fire\/mp40fire/,
  mp44: /weapons\/fire\/mp44fire1/,
  shotgun: /weapons\/fire\/shotgunfire1/,
  p38: /weapons\/fire\/p38fire2/,

  "garand-load": /weapons\/foley\/m1_reload/,
  "thompson-load": /weapons\/foley\/thompsonreload1a/,
  "bar-load": /weapons\/foley\/barreload1/,
  "colt-load": /weapons\/foley\/colt45reload1b/,
  "kar98-load": /weapons\/foley\/karreload1/,
  "mp40-load": /weapons\/foley\/mp40reload1a/,
  "mp44-load": /weapons\/foley\/mp44reload1/,
  "p38-load": /weapons\/foley\/p38reload1/,
  "shotgun-load": /weapons\/foley\/shotgunfill\d/,
  "shotgun-pump": /weapons\/foley\/shotgunrechamber1/,
  "kar98-bolt": /weapons\/foley\/karrechamber1/,
  "garand-ping": /weapons\/foley\/m1_ping/,
  "shell-hard": /weapons\/foley\/pistolshellhard/,
  "shell-wood": /weapons\/foley\/pistolshellmed/,
  "shell-soft": /weapons\/foley\/pistolshellsoft/,
  "gun-drop": /weapons\/foley\/gundrop/,
  "grenade-hard": /weapons\/foley\/grenadebouncehard/,
  "grenade-metal": /weapons\/foley\/grenadebouncemetal/,
  "grenade-soft": /weapons\/foley\/grenadebouncesoft/,
  "grenade-pin": /weapons\/foley\/grenade_pull\./,
  "grenade-throw": /weapons\/foley\/grenade_throw\./,
  "grenade-burst": /weapons\/explo\/explo_grenade/,

  "hit-stone": /weapons\/impact\/wpn_impstone/,
  "hit-wood": /weapons\/impact\/wpn_impwood/,
  "hit-metal": /weapons\/impact\/wpn_impmetal/,
  "hit-earth": /weapons\/impact\/wpn_impdirt/,
  "hit-glass": /weapons\/impact\/wpn_impglass/,
  "hit-water": /weapons\/impact\/wpn_impwater/,
  "hit-body": /weapons\/impact\/wpn_impflesh/,
  "bullet-passes": /wpn_whizby/,

  ...onGrounds("step", ground => new RegExp(`characters/fs_${ground}_\\d`)),
  ...onGrounds("land", ground => new RegExp(`characters/fs_${ground}_land`)),
  "fall-earth": /characters\/body_falldirt/,
  "fall-wood": /characters\/body_fallwood/,
  "fall-metal": /characters\/body_fallmetal/,
  "fall-water": /characters\/body_fallwater/,
  clothes: /characters\/body_mvmtgear/,

  "wind-trees": /amb_windtrees/,
};

const packs = await Packs.open(game);
const names = [...packs.names()].filter(name => name.endsWith(".wav")).sort();
mkdirSync(output, { recursive: true });

let bytes = 0;
for (const [ours, theirs] of Object.entries(RECORDINGS)) {
  const found = names.filter(name => theirs.test(name)).slice(0, MOST);
  if (found.length === 0) throw new Error(`the original game has nothing for ${ours}`);

  for (const [index, name] of found.entries()) {
    const file = await packs.bytes(plain(name));
    bytes += await Bun.write(join(output, `${ours}-${index + 1}.wav`), file);
  }
}
console.log(`${Object.keys(RECORDINGS).length} sounds, ${(bytes / 1e6).toFixed(1)} MB`);

function onGrounds(moment: string, pattern: (ground: string) => RegExp): Record<string, RegExp> {
  const grounds = {
    stone: "stone",
    wood: "wood",
    metal: "metal",
    earth: "dirt",
    sand: "sand",
    snow: "snow",
    grass: "foliage",
    water: "water",
    cloth: "carpet",
  };
  return Object.fromEntries(Object.entries(grounds).map(([ours, theirs]) => [`${moment}-${ours}`, pattern(theirs)]));
}
