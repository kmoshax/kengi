import { mkdir, readdir, rm, symlink } from "node:fs/promises";
import { join } from "node:path";
import { $ } from "bun";

const WITH_TWIGS = "snow_02";
export const WITHOUT_TWIGS = "fresh_snow";

/** Twigs lie in the snow of the scan. A hillside has them every two metres, so whatever is darker than what is around it is taken out. */
export async function takeOutTwigs(materials: string): Promise<void> {
  const from = join(materials, WITH_TWIGS);
  const to = join(materials, WITHOUT_TWIGS);
  await rm(to, { recursive: true, force: true });
  await mkdir(to);
  for (const file of await readdir(from)) if (!file.startsWith("color")) await symlink(join("..", WITH_TWIGS, file), join(to, file));

  const color = join(from, "color.jpg");
  const [size] = (await $`magick identify -format ${"%wx%h!"} ${color}`.text()).split(" ") as [string];
  const tiled = ["-virtual-pixel", "tile"];
  const around = ["(", "+clone", "-resize", "256x256!", ...tiled, "-statistic", "Median", "41x41", "-blur", "0x6", "-resize", size, ")"];
  const darker = ["-compose", "mathematics", "-define", "compose:args=0,-1,1,0", "-composite", "-colorspace", "Gray", "-resize", "12.5%"];
  const grown = [...tiled, "-level", "3.5%,6%", "-morphology", "Dilate", "Disk:3", "-blur", "0x2", "-resize", size];
  const twigs = ["(", "-clone", "1,0", ...darker, ...grown, ")"];
  await $`magick ${color} ${around} ${twigs} -compose over -composite -quality 95 ${join(to, "color.jpg")}`;
}
