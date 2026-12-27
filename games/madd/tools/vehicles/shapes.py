"""Makes shapes of the engine from vehicles in .glb files, one pair for each kind: <kind>.glb with everything, and <kind>_far.glb.

python shapes.py <folder of the vehicles> <folder for shapes> <folder of materials>

Of each kind come its body, whatever its driver holds, every wheel, and all of it as one for far away, and once more for where it is only a few
pixels. A wheel has its axle in its middle, and what is held has there what it turns around. The fourth number of a corner's colour says how
much of the paint it takes."""
import io
import json
import struct
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

sys.path.append(str(Path(__file__).resolve().parents[1] / "city"))
from convert import FIRST_SCAN, NUMBERS, SMOOTH, SURFACES, VERTEX, WIDTHS, write

HELD = ("steering_wheel", "steering")
# Surfaces of the engine: through the first one sees, and the other is dark and smooth, for windows with nothing behind them.
CLEAR = (0.6, 0.66, 0.64, 17)
CLOSED = (0.03, 0.035, 0.036, SURFACES["steel"])
# So many pixels around everything in a picture get the colour beside them, so that nothing black shows from far away.
AROUND = 12
# As wide are the pictures of what is only seen from far away.
FAR_WIDE = 512
# In metres. What is nearer together than this is one corner of the smallest form.
COARSE = 0.24


class Glb:
    def __init__(self, path):
        raw = path.read_bytes()
        length = struct.unpack_from("<I", raw, 12)[0]
        self.about = json.loads(raw[20:20 + length])
        self.bytes = memoryview(raw)[28 + length:]

    def read(self, number):
        about = self.about["accessors"][number]
        view = self.about["bufferViews"][about["bufferView"]]
        kind, width = np.dtype(NUMBERS[about["componentType"]]), WIDTHS[about["type"]]
        first = view.get("byteOffset", 0) + about.get("byteOffset", 0)
        step = view.get("byteStride", kind.itemsize * width)
        return np.ndarray((about["count"], width), kind, self.bytes, first, (step, kind.itemsize))

    def picture(self, name):
        about = next(one for one in self.about["images"] if one["name"].endswith(name))
        view = self.about["bufferViews"][about["bufferView"]]
        first = view.get("byteOffset", 0)
        return Image.open(io.BytesIO(self.bytes[first:first + view["byteLength"]])).convert("RGB")

    def nodes(self):
        return [node for node in self.about["nodes"] if "mesh" in node]

    def parts(self, node):
        """The name of a material, corners around the middle of the node, and three of them for each triangle."""
        for part in self.about["meshes"][node["mesh"]]["primitives"]:
            at, material = part["attributes"], self.about["materials"][part["material"]]["name"]
            corners = np.zeros(self.about["accessors"][at["POSITION"]]["count"], VERTEX)
            corners["position"], corners["normal"] = self.read(at["POSITION"]), self.read(at["NORMAL"])
            corners["color"] = (255, 255, 255, 255 if material == "paint" else 0)
            if "TEXCOORD_0" in at:
                corners["uv"] = self.read(at["TEXCOORD_0"])
            else:
                corners["uv"] = along(corners)
            yield material, corners, self.read(part["indices"]).ravel().astype(np.uint32)


def along(corners):
    """In metres to the side and down, for what has no pictures."""
    place, looks_aside = corners["position"], np.abs(corners["normal"][:, 0]) > np.abs(corners["normal"][:, 2])
    return np.column_stack([np.where(looks_aside, place[:, 2], place[:, 0]), -place[:, 1]])


def moved(corners, node):
    x, y, z, w = node.get("rotation", (0, 0, 0, 1))
    turn = np.array([
        [1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
        [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
        [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)],
    ])
    made = corners.copy()
    made["position"] = corners["position"] @ turn.T + node.get("translation", (0, 0, 0))
    made["normal"] = corners["normal"] @ turn.T
    return made


def shape(pieces, scan, panes=CLEAR):
    """All pieces of one material are drawn at once."""
    by_material = {}
    for material, corners, indices in pieces:
        by_material.setdefault("glass" if "glass" in material else "all", []).append((corners, indices))
    vertices, triangles, parts, looks = [], [], [], []
    corner_count = index_count = 0
    for material, several in by_material.items():
        first = index_count
        for corners, indices in several:
            vertices.append(corners)
            triangles.append(indices + corner_count)
            corner_count += len(corners)
            index_count += len(indices)
        parts.append((first, index_count - first, len(looks), 0))
        looks.append(panes if material == "glass" else (1, 1, 1, FIRST_SCAN))
    return {
        "vertices": np.concatenate(vertices).tobytes(),
        "indices": np.concatenate(triangles).astype("<u4").tobytes(),
        "parts": np.array(parts, "<u4").tobytes(),
        "material": b"".join(struct.pack("<3fI", *look) for look in looks),
        "scans": struct.pack("<48sfI", scan.encode(), 1.0, 0),
    }


def coarse(pieces, picture):
    """All pieces with few corners, which have the colour of the picture there, and nothing else."""
    corners = np.concatenate([one for _, one, _ in pieces])
    firsts = np.cumsum([0] + [len(one) for _, one, _ in pieces])
    triangles = np.concatenate([indices + first for (_, _, indices), first in zip(pieces, firsts)]).reshape(-1, 3)
    sorts = np.concatenate([np.full(len(one), 2 if "glass" in material else material == "paint") for material, one, _ in pieces])

    cells, cell = np.unique(np.floor(corners["position"] / COARSE).astype(int), axis=0, return_inverse=True)
    cell = cell.ravel()
    axis = np.abs(corners["normal"]).argmax(1)
    side = axis * 2 + (np.take_along_axis(corners["normal"], axis[:, None], 1)[:, 0] > 0)
    _, first, group = np.unique(np.column_stack([cell, side, sorts]), axis=0, return_index=True, return_inverse=True)
    group = group.ravel()

    made = np.zeros(len(first), VERTEX)
    made["position"] = mean_of(corners["position"], cell, len(cells))[cell[first]]
    normal = mean_of(corners["normal"], group, len(first))
    made["normal"] = normal / np.maximum(np.linalg.norm(normal, axis=1, keepdims=True), 1e-6)
    made["color"][:, :3] = np.round(255 * mean_of(colors_of(corners, sorts, picture), group, len(first)))
    made["color"][:, 3] = np.where(sorts[first] == 1, 255, 0)
    made["uv"] = along(made)

    kept = triangles[(cell[triangles[:, 0]] != cell[triangles[:, 1]]) & (cell[triangles[:, 1]] != cell[triangles[:, 2]]) & (cell[triangles[:, 2]] != cell[triangles[:, 0]])]
    kept = np.unique(group[kept], axis=0).astype("<u4")
    return {
        "vertices": made.tobytes(),
        "indices": kept.tobytes(),
        "parts": struct.pack("<4I", 0, kept.size, 0, 0),
        "material": struct.pack("<3fI", 1, 1, 1, SMOOTH),
    }


def mean_of(numbers, group, count):
    sums = np.column_stack([np.bincount(group, column, count) for column in numbers.T])
    return sums / np.bincount(group, minlength=count)[:, None]


def colors_of(corners, sorts, picture):
    """As bright as light is, not as a screen shows it."""
    pixels = np.asarray(picture)
    wide, high = picture.size
    place = np.clip((corners["uv"] * (wide, high)).astype(int), 0, (wide - 1, high - 1))
    light = (pixels[place[:, 1], place[:, 0]] / 255.0) ** 2.2
    light[sorts == 2] = CLOSED[:3]
    return light


def material_of(glb, folder, wide=None):
    """The pictures as the engine reads them."""
    folder.mkdir(parents=True, exist_ok=True)
    (folder / "about.json").write_text(json.dumps({"wide": 1.0, "rows": True}))
    packed = glb.picture("_packed")
    shade, rough, _ = packed.split()
    used = covered(glb, packed.size)
    for name, picture in {"color": glb.picture("_color"), "normal": glb.picture("_normal"), "rough": rough, "shade": shade}.items():
        picture = spread(picture, used)
        (picture.resize((wide, wide), Image.Resampling.BOX) if wide else picture).save(folder / f"{name}.png")


def covered(glb, size):
    """Where a picture is on something."""
    mask = Image.new("1", size)
    pen = ImageDraw.Draw(mask)
    for node in glb.nodes():
        for _, corners, indices in glb.parts(node):
            places = corners["uv"][indices].reshape(-1, 3, 2) * size
            for triangle in places:
                pen.polygon([tuple(place) for place in triangle], fill=1)
    return np.array(mask)


def spread(picture, used):
    """Carries what is at the edge of everything a little farther out."""
    pixels, used = np.array(picture), used.copy()
    for _ in range(AROUND):
        for axis, step in ((0, 1), (0, -1), (1, 1), (1, -1)):
            beside, was_used = np.roll(pixels, step, axis), np.roll(used, step, axis)
            fresh = was_used & ~used
            pixels[fresh] = beside[fresh]
            used |= was_used
    return Image.fromarray(pixels)


def convert(near, far, name, shapes, materials):
    scan = f"vehicle_{name}"
    material_of(near, materials / scan)
    body = []
    for node in near.nodes():
        if node["name"] in HELD:
            write(shapes / f"{name}Helm.kengi", shape(near.parts(node), scan))
        elif node["name"].startswith("wheel_"):
            place = "".join(word.capitalize() for word in node["name"].split("_")[1:])
            write(shapes / f"{name}{place}.kengi", shape(near.parts(node), scan))
        else:
            body += [(material, moved(corners, node), indices) for material, corners, indices in near.parts(node)]
    write(shapes / f"{name}.kengi", shape(body, scan))

    # Its pictures are arranged in another way than those of the near one.
    scan += "_far"
    material_of(far, materials / scan, FAR_WIDE)
    whole = [(material, moved(corners, node), indices) for node in far.nodes() for material, corners, indices in far.parts(node)]
    write(shapes / f"{name}Far.kengi", shape(whole, scan, CLOSED))
    write(shapes / f"{name}Tiny.kengi", coarse(whole, far.picture("_color")))


def main():
    folder, shapes, materials = map(Path, sys.argv[1:4])
    for path in sorted(folder.glob("*_far.glb")):
        name = path.stem.removesuffix("_far")
        convert(Glb(folder / f"{name}.glb"), Glb(path), name, shapes, materials)
        print(name)


if __name__ == "__main__":
    main()
