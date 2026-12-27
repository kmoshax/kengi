"""Makes a map of the engine from a city in two .glb files: near ones with every detail, and far ones with bare houses. Of the whole city it
also makes the picture city.png for the screen.

python convert.py <folder of the city> <map.kengi> <folder of materials> (<folder of pictures> | <x> <y> <how far>)

With three numbers only those tiles are taken that are so near to a place on the plan, for a small map to try things on.

The files are made of tiles whose names end with their numbers. Whatever stands there more than once is a copy. The engine shows a tile from the
near file, or the same tile from the far one."""
import json
import re
import struct
import sys
from functools import cache
from pathlib import Path

import numpy as np
from PIL import Image

from area import Area
from lighter import lighter
from places import places_of
from plan import picture_of
from stops import solids_of

ZIG = Path(__file__).resolve().parents[4] / "engine"
FIRST_SCAN = 256
# Surfaces that the engine makes from numbers, for what has no pictures. See `Surface` in engine/shaders/layout.zig.
SURFACES = {"glass": 21, "iron": 4, "steel": 19, "lamp": 20}
SMOOTH = 0
VERTEX = np.dtype([("position", "<3f4"), ("color", "u1", 4), ("normal", "<3f4"), ("joints", "u1", 4), ("uv", "<2f4"), ("weights", "u1", 4), ("open", "<u4")])
NUMBERS = {5120: np.int8, 5121: np.uint8, 5122: np.int16, 5123: np.uint16, 5125: np.uint32, 5126: np.float32}
WIDTHS = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}


class Glb:
    def __init__(self, path, area):
        self.area, self.folder = area, path.parent
        raw = path.read_bytes()
        length = struct.unpack_from("<I", raw, 12)[0]
        self.about = json.loads(raw[20:20 + length])
        self.bytes = memoryview(raw)[28 + length:]

    def read(self, number):
        """Numbers that stand for parts of one are given as floats."""
        about = self.about["accessors"][number]
        view = self.about["bufferViews"][about["bufferView"]]
        kind, width = np.dtype(NUMBERS[about["componentType"]]), WIDTHS[about["type"]]
        step = view.get("byteStride", kind.itemsize * width)
        first = view["byteOffset"] + about.get("byteOffset", 0)
        rows = np.ndarray((about["count"], width), kind, self.bytes, first, (step, kind.itemsize))
        return rows.astype(np.float32) / np.iinfo(kind).max if about.get("normalized") else rows

    def nodes(self):
        """The name of each, its tile, its mesh and its copies."""
        for node in self.about["nodes"]:
            name, column, row = node["name"].rsplit("_", 2)
            copies = node.get("extensions", {}).get("EXT_mesh_gpu_instancing")
            tile = (int(column), int(row))
            if self.area.has_tile(tile):
                yield name, tile, node["mesh"], copies and {key: self.read(at) for key, at in copies["attributes"].items()}

    def parts(self, mesh):
        for part in self.about["meshes"][mesh]["primitives"]:
            at = part["attributes"]
            position = self.read(at["POSITION"])
            made = np.zeros(len(position), VERTEX)
            made["position"], made["normal"] = position, self.read(at["NORMAL"])
            if "TEXCOORD_0" in at:
                made["uv"] = self.read(at["TEXCOORD_0"]) * self.metres(self.about["materials"][part["material"]])
            made["color"] = np.clip(np.round(self.read(at["COLOR_0"]) * 255), 0, 255) if "COLOR_0" in at else 255 // self.brightest(mesh)
            yield self.about["materials"][part["material"]]["name"], made, self.read(part["indices"]).ravel().astype(np.uint32)

    def picture_of(self, material):
        """Its file, and how many of it fit into a metre: to the right, and down."""
        picture = material["pbrMetallicRoughness"].get("baseColorTexture")
        if not picture:
            return None, (1, 1)
        path = self.folder / self.about["images"][self.about["textures"][picture["index"]]["source"]]["uri"]
        return path, picture.get("extensions", {}).get("KHR_texture_transform", {}).get("scale", (1, 1))

    def metres(self, material):
        """What makes metres of the numbers at its corners, to the right and down. The engine knows how wide a picture is, and so how high."""
        path, (right, down) = self.picture_of(material)
        if not path:
            return 1, 1
        width, height = size_of(path)
        return 1, down / right * height / width

    @staticmethod
    def turned(quaternions):
        """The three ways that x, y and z go."""
        x, y, z, w = quaternions.T
        right = np.stack([1 - 2 * (y * y + z * z), 2 * (x * y + z * w), 2 * (x * z - y * w)], 1)
        up = np.stack([2 * (x * y - z * w), 1 - 2 * (x * x + z * z), 2 * (y * z + x * w)], 1)
        back = np.stack([2 * (x * z + y * w), 2 * (y * z - x * w), 1 - 2 * (x * x + y * y)], 1)
        return right, up, back

    def brightest(self, mesh):
        """What all colours of its corners are divided by."""
        return int(self.about["meshes"][mesh].get("extras", {}).get("color_room", 1))


class City:
    def __init__(self, folder, materials):
        self.folder, self.materials = folder, materials
        self.vertices, self.indices, self.parts, self.kinds, self.copies, self.dyes = [], [], [], [], [], []
        self.vertex_count = self.index_count = 0
        self.names, self.looks, self.scans = {}, [], []

    def add_part(self, glb, material, vertices, indices):
        self.parts.append((self.index_count, len(indices), self.look(glb, material), 0))
        self.vertices.append(vertices)
        self.indices.append((indices + self.vertex_count).astype("<u4"))
        self.vertex_count += len(vertices)
        self.index_count += len(indices)

    def add_joined(self, glb, pieces):
        """Parts of one material become one. Gives the first and how many."""
        first = len(self.parts)
        by_material = {}
        for material, vertices, indices in pieces:
            by_material.setdefault(material, []).append((vertices, indices))
        for material, several in by_material.items():
            starts = np.cumsum([0] + [len(vertices) for vertices, _ in several])
            self.add_part(glb, material, np.concatenate([one[0] for one in several]), np.concatenate([one[1] + start for one, start in zip(several, starts)]))
        return first, len(self.parts) - first

    def look(self, glb, name):
        if name not in self.names:
            about = next(one for one in glb.about["materials"] if one["name"] == name)
            tint = about["pbrMetallicRoughness"]["baseColorFactor"][:3]
            path, times = glb.picture_of(about)
            self.names[name] = len(self.looks)
            self.looks.append((*tint, self.scan(path, times[0], about) if path else SURFACES.get(name, SMOOTH)))
        return self.names[name]

    def scan(self, path, times, about):
        name = "city_" + re.sub(r"\W", "_", path.parent.name)
        prepare(path, self.materials / name, about)
        self.scans.append(struct.pack("<48sfI", name.encode(), 1 / times, 0))
        return FIRST_SCAN + len(self.scans) - 1


@cache
def size_of(path):
    with Image.open(path) as picture:
        return picture.size


def prepare(path, folder, about):
    """The pictures as the engine reads them. Where nothing is becomes a picture of its own."""
    folder.mkdir(parents=True, exist_ok=True)
    (folder / "about.json").write_text(json.dumps({"wide": 1.0, "rows": True}))
    color = Image.open(path)
    has_holes = about.get("alphaMode", "OPAQUE") != "OPAQUE"
    if has_holes:
        color = color.convert("RGBA")
        color.getchannel("A").save(folder / "cover.png")
        color.convert("RGB").save(folder / "color.png")
    for file in path.parent.iterdir():
        if file.stem not in ("color", "normal", "rough", "shade", "height") or (has_holes and file.stem == "color"):
            continue
        link = folder / file.name
        if not link.exists():
            link.symlink_to(file.resolve())


def placed(vertices, copies, number):
    right, up, back = (way[number] * copies["SCALE"][number] for way in Glb.turned(copies["ROTATION"]))
    made = vertices.copy()
    x, y, z = vertices["position"].T
    made["position"] = copies["TRANSLATION"][number] + x[:, None] * right + y[:, None] * up + z[:, None] * back
    x, y, z = vertices["normal"].T
    normal = x[:, None] * right + y[:, None] * up + z[:, None] * back
    made["normal"] = normal / np.maximum(np.linalg.norm(normal, axis=1, keepdims=True), 1e-9)
    made["color"][:, :3] = np.clip(vertices["color"][:, :3] * copies["_COLOR_0"][number][:3], 0, 255)
    return made


def tiles_of(glb, wanted):
    """All triangles of each tile. Copies are laid down as triangles."""
    tiles = {}
    for name, tile, mesh, copies in glb.nodes():
        if not wanted(name, copies):
            continue
        for material, vertices, indices in glb.parts(mesh):
            here = tiles.setdefault(tile, [])
            if copies is None:
                here.append((material, vertices, indices))
            else:
                here += [(material, placed(vertices, copies, number), indices) for number in range(len(copies["TRANSLATION"]))]
    return tiles


def convert(near, far, houses, area, folder, materials):
    city = City(folder, materials)

    # What is seen from everywhere comes first, then the tiles, and the kinds last.
    for pieces in tiles_of(near, lambda name, copies: copies is None and name == "landmark").values():
        city.add_joined(near, pieces)
    ground = tiles_of(near, lambda name, copies: copies is None and name == "ground")
    ground = {tile: [piece for piece in pieces if piece[0] != "water"] for tile, pieces in ground.items()}
    details, bare = tiles_of(near, lambda name, copies: copies is None and name in ("city", "wires")), tiles_of(far, lambda name, copies: True)
    for more, of in ((ground, details), (lighter(ground), bare)):
        for tile, pieces in more.items():
            of.setdefault(tile, []).extend(pieces)
    cells = []
    for tile in sorted(tile for tile in set(details) | set(bare) if details.get(tile) or bare.get(tile)):
        corners = np.concatenate([vertices["position"] for _, vertices, _ in details.get(tile, []) + bare.get(tile, [])])
        spans = [*city.add_joined(near, details.get(tile, [])), *city.add_joined(far, bare.get(tile, []))]
        cells.append((tile, struct.pack("<3f3f4I", *corners.min(axis=0), *corners.max(axis=0), *spans)))

    known, copy_count, spans = {}, 0, {}
    for name, tile, mesh, copies in sorted(near.nodes(), key=lambda node: node[1]):
        if copies is None or name.startswith("vehicles."):
            continue
        if mesh not in known:
            known[mesh] = len(city.kinds)
            city.kinds.append((name, *city.add_joined(near, near.parts(mesh))))
        first, count = spans.get(tile, (copy_count, 0))
        spans[tile] = (first, count + len(copies["TRANSLATION"]))
        copy_count += len(copies["TRANSLATION"])
        ways = [way * copies["SCALE"] for way in Glb.turned(copies["ROTATION"])]
        rows = np.column_stack([copies["TRANSLATION"], *ways]).astype("<f4")
        city.copies.append(np.concatenate([rows.view("<u4"), np.full((len(rows), 1), known[mesh], "<u4")], axis=1))
        city.dyes.append(copies["_COLOR_0"][:, :3] * near.brightest(mesh))
    brightest = near.brightest(0)
    return {
        "vertices": np.concatenate(city.vertices).tobytes(),
        "indices": np.concatenate(city.indices).tobytes(),
        "parts": np.array(city.parts, "<u4").tobytes(),
        "kinds": b"".join(struct.pack("<12sII", name.split(".")[-1].encode()[:12], first, count) for name, first, count in city.kinds),
        "copies": np.concatenate(city.copies).tobytes(),
        "dyes": np.concatenate([np.full((1, 3), brightest), *city.dyes]).astype("<f4").tobytes(),
        "cells": b"".join(about + struct.pack("<2I", *spans.get(tile, (0, 0))) for tile, about in cells),
        "material": b"".join(struct.pack("<3fI", *look) for look in city.looks),
        "scans": b"".join(city.scans),
        **solids_of(near, houses),
        "places": places_of(json.loads((folder / "vehicles.json").read_text()), houses, area),
    }


def marks():
    """Each section carries a number made from the fields of its items, so that no other version of the engine reads it."""
    scene = (ZIG / "scene" / "scene.zig").read_text()
    sizes = {"[3]f32": 12, "f32": 4, "u32": 4, "[12]u8": 12, "[48]u8": 48, "gpu.Surface": 4, "[2]f32": 8, "[4]u8": 4, "Span": 8, "physics.Stuff": 4}
    layout = (ZIG / "shaders" / "layout.zig").read_text()
    names = {"vertices": "Vertex", "parts": "Part", "kinds": "Kind", "copies": "Copy", "dyes": "Dye", "cells": "Cell", "material": "Material", "scans": "Scan", "places": "Place", "solids": "Solid"}
    made = {"indices": mark_of("4"), "faces": mark_of("normal 12, far 4, ")}
    for section, name in names.items():
        text = layout if name in ("Vertex", "Material") else scene
        body = re.search(rf"pub const {name} = extern struct \{{(.*?)\n?\}};", text, re.S).group(1)
        body = re.sub(r"packed struct\(u32\) \{.*?\}", "u32", body, flags=re.S)
        fields = re.findall(r"^\s*(?!pub |//)(\w+): (enum\(u32\)|[\[\]\w.]+)", re.sub(r"///.*", "", body).replace(", ", ",\n"), re.M)
        made[section] = mark_of("".join(f"{field} {sizes.get(kind, 4)}, " for field, kind in fields))
    return made


def mark_of(text):
    number = 0x811C9DC5
    for byte in text.encode():
        number = (number ^ byte) * 0x01000193 & 0xFFFFFFFF
    return number


def write(path, sections):
    at = 16 + 32 * len(sections)
    heads, bodies = [], []
    for (name, body), known in zip(sections.items(), [marks()] * len(sections)):
        padding = -at % 16
        bodies += [bytes(padding), body]
        at += padding
        heads.append(struct.pack("<8sIII12x", name.encode(), at, len(body), known[name]))
        at += len(body)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(b"".join([struct.pack("<8sII", b"KENGI002", len(sections), 0), *heads, *bodies]))


def main():
    folder, path, materials = map(Path, sys.argv[1:4])
    is_whole = len(sys.argv) == 5
    area = Area(folder, None if is_whole else [float(number) for number in sys.argv[4:]])
    near, far = Glb(folder / "desouk.glb", area), Glb(folder / "desouk_far.glb", area)
    houses = [house for house in json.loads((folder / "houses.json").read_text()) if area.has(house["outline"][:1])[0]]
    sections = convert(near, far, houses, area, folder, materials)
    if is_whole:
        picture_of(near, houses).save(Path(sys.argv[4]) / "city.png")
    write(path, sections)
    print({name: f"{len(body) / 1e6:.1f} MB" for name, body in sections.items()})


if __name__ == "__main__":
    main()
