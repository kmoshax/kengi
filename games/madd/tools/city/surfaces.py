"""Paints what covers most of a city as light finds it there: streets, bare ground, roofs, painted fronts and bare brick.

A picture of the city says what is where. What is painted here says how much light each colour sends back, which is measured (see
docs/research/materials.md), and where years have left dust, stains, cracks and repairs. A scan under it says what all of it looks like
from near, so a picture may be as wide as a street is long and still be sharp before the eye.

Every picture joins itself on all sides."""
import json
from functools import cache
from pathlib import Path
from typing import Callable, NamedTuple

import numpy as np
from PIL import Image

BAY, STOREY = 3.4, 3.05

DUST = np.array((0.300, 0.245, 0.180))
SOOT = np.array((0.060, 0.054, 0.047))


class Surface(NamedTuple):
    # Gives the light that each place sends back, from 0 to 1, for a folder with the pictures of the city.
    paint: Callable
    # So much of what corners count lies in it, from left to right, and so many metres are that.
    counted: float = 0
    metres: float = 0
    # The scan that says how it looks from near.
    over: str = ""
    # Without one the picture lies in rows, and has the bumps of this picture of the city.
    bumps: str = ""


def linear(path):
    picture = np.asarray(Image.open(path).convert("RGB"), np.float32) / 255
    return np.where(picture <= 0.04045, picture / 12.92, ((picture + 0.055) / 1.055) ** 2.4).astype(np.float32)


def on_screen(light):
    light = np.clip(light, 0, 1)
    return Image.fromarray((np.where(light <= 0.0031308, light * 12.92, 1.055 * light ** (1 / 2.4) - 0.055) * 255 + 0.5).astype(np.uint8))


def smooth(value, low, high):
    value = np.clip((value - low) / (high - low), 0, 1)
    return value * value * (3 - 2 * value)


@cache
def clouds(size, seed, across, power=1.0, stretch=1.0):
    """Noise from 0 to 1. `across` is how many blotches lie side by side, and `stretch` pulls them downwards. With more `power` their edges are
    less torn."""
    right, down = np.meshgrid(np.fft.fftfreq(size) * size, np.fft.fftfreq(size) * size)
    strength = 1 / (1 + (np.hypot(right, down * stretch) / across) ** 2) ** power
    noise = np.fft.ifft2(np.fft.fft2(np.random.default_rng(seed).normal(size=(size, size))) * strength).real
    low, high = np.percentile(noise, (1, 99))
    return np.clip((noise - low) / (high - low), 0, 1).astype(np.float32)


def lines(size, seed, across, wide):
    """Cracks: where noise is exactly in its middle. `wide` is their share of the noise."""
    return np.exp(-(((clouds(size, seed, across, 1.5) - 0.5) / wide) ** 2))


def mixed(below, above, share):
    return below + (above - below) * share[..., None]


def light_of(color):
    return color @ np.array((0.2126, 0.7152, 0.0722), np.float32)


def asphalt(city, size=2048):
    """Dark, ground gray by wheels, with trenches that were filled later, cracks and oil. Dust lies on it only thinly."""
    color = np.ones((size, size, 3), np.float32) * (0.106, 0.107, 0.107)
    color *= (0.70 + 0.60 * clouds(size, 1, 4))[..., None]
    color = mixed(color, np.array((0.070, 0.068, 0.066)), 0.65 * trenches(size, 2, 5))
    color = mixed(color, np.array((0.150, 0.143, 0.132)), 0.50 * trenches(size, 3, 4))
    color = mixed(color, DUST, 0.22 * smooth(clouds(size, 4, 9), 0.48, 0.95))
    color = mixed(color, SOOT * 0.7, 0.50 * smooth(clouds(size, 6, 14), 0.72, 1.0))
    return mixed(color, SOOT * 0.5, 0.75 * lines(size, 7, 9, 0.0016) * smooth(clouds(size, 8, 5), 0.45, 0.70))


def trenches(size, seed, count):
    """Rectangles with torn edges, from 0 to 1. Those who dig go along the street or across it."""
    choose = np.random.default_rng(seed)
    y, x = np.meshgrid(np.arange(size) / size, np.arange(size) / size, indexing="ij")
    torn = (clouds(size, seed + 40, 30, 1.3) - 0.5) * 0.012
    found = np.zeros((size, size), np.float32)
    for _ in range(count):
        half = choose.uniform(0.02, 0.045), choose.uniform(0.08, 0.26)
        half = half if choose.random() < 0.5 else half[::-1]
        across = np.abs((x - choose.random() + 0.5) % 1 - 0.5) - half[0]
        down = np.abs((y - choose.random() + 0.5) % 1 - 0.5) - half[1]
        found = np.maximum(found, 1 - smooth(np.maximum(across, down) + torn, -0.0015, 0.0015))
    return found


def dusty_street(city, size=2048):
    """Asphalt that shows only where wheels and feet have cleared it."""
    lying = 0.18 + 0.72 * smooth(clouds(size, 11, 6), 0.15, 0.85)
    color = mixed(np.ones((size, size, 3)) * (0.112, 0.105, 0.096), np.array((0.262, 0.219, 0.168)), lying)
    color *= (0.84 + 0.32 * clouds(size, 14, 30))[..., None]
    return mixed(color, SOOT, 0.45 * smooth(clouds(size, 15, 12), 0.70, 1.0))


def dirt(city, size=2048):
    """Clay of the delta, trodden hard and dark where it is damp, with pale dust on top."""
    color = np.ones((size, size, 3)) * (0.262, 0.232, 0.204)
    color = mixed(color, np.array((0.360, 0.322, 0.280)), 0.8 * smooth(clouds(size, 21, 8), 0.40, 1.0))
    color = mixed(color, np.array((0.130, 0.114, 0.100)), 0.70 * smooth(clouds(size, 23, 7), 0.50, 1.0))
    return color * (0.84 + 0.32 * clouds(size, 24, 60))[..., None]


def roof(city, size=2048):
    """A bare slab: gray screed in fields, sand that the wind left, and dark places where rain stood. Houses dye it."""
    color = np.ones((size, size, 3)) * (0.186, 0.186, 0.183)
    color *= (0.76 + 0.48 * clouds(size, 31, 4))[..., None]
    color = mixed(color, np.array((0.262, 0.243, 0.212)), 0.75 * smooth(clouds(size, 32, 7), 0.42, 0.95))
    color = mixed(color, np.array((0.086, 0.088, 0.090)), 0.60 * smooth(clouds(size, 34, 6), 0.55, 1.0))
    across = np.abs((np.arange(size) / size * 4 + 0.5) % 1 - 0.5) * 4
    joint = np.exp(-((np.minimum(across[:, None], across[None]) / 0.018) ** 2))
    return mixed(color, SOOT, 0.45 * joint * smooth(clouds(size, 35, 12), 0.25, 0.60))


def front(city, size=2048):
    """Paint on plaster. The city knows where water runs from its sills. Here the runs are as dark as they are, and paint has faded, was
    mended with another one, and has come off where it is damp."""
    drawn = linear(city / "plaster_front" / "color.jpg")
    drawn = np.asarray(drawn if len(drawn) == size else drawn[:: len(drawn) // size, :: len(drawn) // size])
    clean = np.percentile(light_of(drawn), 90)
    runs = np.clip(1 - light_of(drawn) / clean, 0, 1)

    color = np.ones((size, size, 3), np.float32) * 0.82
    color *= (0.88 + 0.20 * clouds(size, 51, 4))[..., None]
    mended = smooth(clouds(size, 52, 7, 1.7), 0.80, 0.815)
    color = mixed(color, color * (0.93, 0.925, 0.91), mended)
    bare = smooth(clouds(size, 53, 9, 1.2), 0.965, 0.985)
    color = mixed(color, np.array((0.52, 0.52, 0.50)) * (0.8 + 0.4 * clouds(size, 55, 80))[..., None], 0.55 * bare)

    rain = smooth(clouds(size, 56, 46, 1.4, stretch=16), 0.55, 1.0) * smooth(clouds(size, 57, 5), 0.30, 0.80)
    grime = np.clip(1.4 * runs + 0.20 * rain + 0.08 * smooth(clouds(size, 58, 5), 0.40, 1.0), 0, 0.80)
    color = color * (1 - grime[..., None] * np.array((0.80, 0.83, 0.86)))
    return color * (1 - 0.5 * lines(size, 59, 8, 0.0012) * smooth(clouds(size, 60, 4), 0.50, 0.70))[..., None]


def front_far(city):
    """The same front with the windows that the city has drawn on it, so that nobody sees the one take the place of the other."""
    drawn, plain = linear(city / "front_far" / "color.jpg"), linear(city / "plaster_front" / "color.jpg")
    size = len(drawn)

    def halved(picture):
        return np.stack([np.asarray(Image.fromarray(picture[..., part].astype(np.float32)).resize((size, size), Image.BOX)) for part in range(3)], axis=2)

    return drawn * halved(front(city)) / np.maximum(halved(plain), 0.05)


def bricks(tone, seed):
    """Red clay, burnt unevenly, between gray mortar that was smeared over it. `tone` is a gray picture of bricks, where mortar is light."""
    size = len(tone)
    tone = tone / tone.mean()
    burnt = clouds(size, seed, 24)
    color = mixed(np.ones((size, size, 3)) * (0.285, 0.128, 0.070), np.array((0.190, 0.100, 0.068)), burnt)
    color = mixed(color * tone[..., None] ** 1.2, np.array((0.300, 0.262, 0.215)), 0.85 * smooth(tone, 1.25, 1.75))
    smeared = smooth(clouds(size, seed + 1, 12), 0.45, 0.95)
    return mixed(color, np.array((0.262, 0.222, 0.180)) * (0.6 + 0.4 * tone[..., None]), 0.55 * smeared)


def bare_brick(city):
    return bricks(light_of(linear(city / "brick" / "color.jpg")), 71)


def brick_frame(city):
    """Bricks between columns and beams, which the city has drawn. Concrete is as gray as it was."""
    drawn = linear(city / "brick_frame" / "color.jpg")
    is_brick = smooth(drawn[..., 0] / np.maximum(drawn[..., 2], 1e-3), 1.35, 1.60)
    is_brick = np.asarray(Image.fromarray(is_brick.astype(np.float32)).resize((256, 256), Image.BOX).resize(is_brick.shape[::-1], Image.NEAREST)) > 0.5
    tone = np.where(is_brick, light_of(drawn), light_of(drawn)[is_brick].mean())
    concrete = drawn * (0.90, 0.88, 0.86) * (0.75 + 0.45 * clouds(len(drawn), 81, 6))[..., None]
    return np.where(is_brick[..., None], bricks(tone, 82), concrete)


def concrete(city):
    """Gray, and darker where water ran over it."""
    drawn = linear(city / "concrete_pale" / "color.jpg")
    return drawn / drawn.mean(axis=(0, 1)) * (0.225, 0.218, 0.205)


WALLS = ("plaster_front", "brick_frame", "plaster", "worn_plaster", "brick")
# Pictures of the city from which others are painted.
DRAWN = ("plaster_front", "front_far", "brick_frame", "brick", "concrete_pale")
SURFACES = {
    "asphalt_wide": Surface(asphalt, 20, 20, "asphalt"),
    "dusty_street_wide": Surface(dusty_street, 18, 18, "asphalt"),
    "dirt_pale": Surface(dirt, 17, 17, "gravelly_sand"),
    "roof": Surface(roof, 16, 16, "concrete_floor_worn_001"),
    "plaster_front": Surface(front, 4, 4 * BAY, "plaster_grey_04"),
    "front_far": Surface(front_far, bumps="front_far"),
    "brick_frame": Surface(brick_frame, bumps="brick_frame"),
    "brick_pale": Surface(bare_brick, bumps="brick"),
    "concrete_pale": Surface(concrete, bumps="concrete"),
}
# Scans that lie under a picture, and how many metres each shows. They are pictures of the city, or lie among the materials of all games.
NEAR = {"asphalt": 2.6, "gravelly_sand": 2.48, "concrete_floor_worn_001": 3.0, "plaster_grey_04": 1.5}


def paint(surface, city, folder):
    """Writes the picture into a folder of the materials, unless it is there. Its bumps stay those of the city."""
    picture = folder / "color.png"
    sources = [Path(__file__), *(city / name / "color.jpg" for name in DRAWN)]
    is_done = picture.exists() and not picture.is_symlink() and picture.stat().st_mtime > max(source.stat().st_mtime for source in sources if source.exists())
    if is_done:
        return
    for old in folder.iterdir():
        old.unlink()
    on_screen(surface.paint(city)).save(picture, compress_level=1)
    if not surface.over:
        for kind in ("normal", "rough"):
            bumps = city / surface.bumps / f"{kind}.jpg"
            if bumps.exists():
                (folder / bumps.name).symlink_to(bumps.resolve())


def prepare_near(name, city, materials):
    """A folder with the scan as it lies under a picture: it may be moved, but not turned, and corners say which way is up. Gives its name."""
    own = city / name
    source = own if own.exists() else materials / name
    folder = materials / f"{city.parent.name}_{name}_near"
    folder.mkdir(parents=True, exist_ok=True)
    (folder / "about.json").write_text(json.dumps({"wide": NEAR[name], "grain": True}))
    color = folder / "color.png"
    if not color.exists() or color.stat().st_mtime < Path(__file__).stat().st_mtime:
        on_screen(np.repeat(0.4 * evened(light_of(linear(next(source.glob("color.*")))), NEAR[name])[..., None], 3, axis=2)).save(color, compress_level=1)
    for file in source.iterdir():
        if file.stem in ("normal", "rough", "shade", "height") and not (folder / file.name).exists():
            (folder / file.name).symlink_to(file.resolve())
    return folder.name


def evened(light, metres, small=0.12):
    """Without what is lighter or darker over more than so many metres, because the picture above says that, and it would be seen again and
    again. Its average is 1."""
    size, few = len(light), round(metres / small)
    around = np.pad(np.asarray(Image.fromarray(light.astype(np.float32)).resize((few, few), Image.BOX)), 2, mode="wrap")
    wide = Image.fromarray(around).resize((size, size), Image.BICUBIC, (2, 2, few + 2, few + 2))
    even = np.clip(light / np.maximum(np.asarray(wide), 1e-3), 0.3, 2.4)
    return even / even.mean()


def dusty_at_foot(part):
    """Rain throws the dust of the street against the lowest metre of a wall. The corners below the ground are the darkest."""
    if part.material not in WALLS:
        return part
    vertices = part.vertices.copy()
    is_foot = vertices["position"][:, 1] < 0
    vertices["color"][is_foot, :3] = vertices["color"][is_foot, :3] * (0.70, 0.65, 0.58)
    return part._replace(vertices=vertices)
