"""Makes a map of the engine from the files of a city. Of the whole city it also makes the picture for the screen, with the name of the map.

python convert.py <folder of the city> <map.kengi> <folder of materials> (<folder of pictures> | <x> <y> <how far>)

With three numbers only those tiles are taken that are so near to a place on the plan, for a small map to try things on.

The engine shows a tile as it is from near or as it is from far away."""
import json
import re
import struct
import sys
from pathlib import Path

import numpy as np
from PIL import Image

import desouk
import kafrelsheikh
from crowns import LEAVES, as_crowns
from glb import ways_of
from lighter import lighter
from parking import parked
from places import places_of
from plan import picture_of
from surfaces import SURFACES, dusty_at_foot, paint, prepare_near

ZIG = Path(__file__).resolve().parents[4] / "engine"
FIRST_SCAN = 256
# Surfaces that the engine makes from numbers, for what has no pictures. See `Surface` in engine/shaders/layout.zig.
PANE, CLEAR, IRON, STEEL, LAMP, DULL, GLOSSY = 21, 17, 4, 19, 20, 22, 23
FROM_NUMBERS = {
    "glass": PANE, "smoked_glass": PANE, "blue_glass": PANE, "sky_glass": PANE, "clear_glass": CLEAR, "clear_green": CLEAR, "clear_blue": CLEAR,
    "iron": IRON, "steel": STEEL, "lamp": LAMP, "neon": LAMP, "ceiling_light": LAMP,
    "marble": GLOSSY, "plastic": GLOSSY, "enamel": GLOSSY, "stele_gold": GLOSSY, "car_paint": GLOSSY, "panel": GLOSSY,
}
CITIES = {"desouk": desouk.read, "kafrelsheikh": kafrelsheikh.read}


class Map:
    """The lists of the file, as they grow."""

    def __init__(self, town, materials):
        self.town, self.materials = town, materials
        self.vertices, self.indices, self.parts, self.kinds, self.copies, self.dyes = [], [], [], [], [], []
        self.vertex_count = self.index_count = 0
        self.names, self.looks, self.scans = {}, [], []

    def add_part(self, material, vertices, indices):
        self.parts.append((self.index_count, len(indices), self.look(material), 0))
        self.vertices.append(self.laid(material, vertices))
        self.indices.append((indices + self.vertex_count).astype("<u4"))
        self.vertex_count += len(vertices)
        self.index_count += len(indices)

    def add_joined(self, parts):
        """Parts of one material become one. Gives the first and how many."""
        first = len(self.parts)
        by_material = {}
        for material, vertices, indices in parts:
            by_material.setdefault(material, []).append((vertices, indices))
        for material, several in by_material.items():
            starts = np.cumsum([0] + [len(vertices) for vertices, _ in several])
            self.add_part(material, np.concatenate([one[0] for one in several]), np.concatenate([one[1] + start for one, start in zip(several, starts)]))
        return first, len(self.parts) - first

    def laid(self, name, vertices):
        """Corners count metres, but pictures where a picture lies over a scan."""
        path, _, _ = self.picture_of(name)
        surface = path and SURFACES.get(path.parent.name)
        if not surface or not surface.over:
            return vertices
        vertices = vertices.copy()
        vertices["uv"] /= surface.counted
        return vertices

    def picture_of(self, name):
        """Its file, how many of it fit into a metre, and all that its city says about the material."""
        glb = next(glb for glb in self.town.files if name in glb.materials)
        path, (times, _) = glb.picture_of(glb.materials[name])
        return path, times, glb.materials[name]

    def look(self, name):
        if name not in self.names:
            path, times, about = self.picture_of(name)
            tint = about["pbrMetallicRoughness"]["baseColorFactor"][:3]
            self.names[name] = len(self.looks)
            self.looks.append((*tint, self.scan(path, times, about) if path else FROM_NUMBERS.get(name, DULL)))
        return self.names[name]

    def scan(self, path, times, about):
        surface = SURFACES.get(path.parent.name)
        name = f"{path.parents[2].name}_{re.sub(r'\W', '_', path.parent.name)}"
        folder = self.materials / (f"{name}_painted" if surface and surface.over else name)
        folder.mkdir(parents=True, exist_ok=True)
        if surface:
            paint(surface, path.parents[1], folder)
        else:
            link(path, folder, about)

        wide = 1 / times
        described = {"wide": 1.0, "rows": True, "leaf": path.parent.name in LEAVES + ("frond", "reeds", "crop")}
        if surface and surface.over:
            wide = surface.metres
            described = {"wide": wide, "over": prepare_near(surface.over, path.parents[1], self.materials)}
        (folder / "about.json").write_text(json.dumps(described))
        self.scans.append(struct.pack("<48sfI", folder.name.encode(), wide, 0))
        return FIRST_SCAN + len(self.scans) - 1


def link(path, folder, about):
    """The pictures as the engine reads them. Where nothing is becomes a picture of its own."""
    has_holes = about.get("alphaMode", "OPAQUE") != "OPAQUE"
    if has_holes:
        color = Image.open(path).convert("RGBA")
        color.getchannel("A").save(folder / "cover.png")
        color.convert("RGB").save(folder / "color.png")
    for file in path.parent.iterdir():
        if file.stem not in ("color", "normal", "rough", "shade", "height") or (has_holes and file.stem == "color"):
            continue
        if not (folder / file.name).exists():
            (folder / file.name).symlink_to(file.resolve())


def convert(town, materials):
    made = Map(town, materials)

    # What is seen from everywhere comes first, then the tiles, and the kinds last.
    made.add_joined(town.always)
    bare = lighter(town.ground, town.fine_ground)
    cells = []
    for tile in sorted({*town.ground, *town.near, *town.far}):
        near = town.ground.get(tile, []) + [dusty_at_foot(part) for part in town.near.get(tile, [])]
        far = bare.get(tile, []) + town.far.get(tile, [])
        if near or far:
            corners = np.concatenate([part.vertices["position"] for part in near + far])
            cells.append((tile, struct.pack("<3f3f4I", *corners.min(axis=0), *corners.max(axis=0), *made.add_joined(near), *made.add_joined(far))))

    glb = town.files[0]
    known, copy_count, spans = {}, 0, {}
    for name, tile, mesh, copies in sorted(town.copies, key=lambda node: node.tile):
        if mesh not in known:
            known[mesh] = len(made.kinds)
            made.kinds.append((name, *made.add_joined(as_crowns(glb.parts(mesh)))))
        first, count = spans.get(tile, (copy_count, 0))
        spans[tile] = (first, count + len(copies["TRANSLATION"]))
        copy_count += len(copies["TRANSLATION"])
        rows = np.column_stack([copies["TRANSLATION"], *ways_of(copies)]).astype("<f4")
        made.copies.append(np.concatenate([rows.view("<u4"), np.full((len(rows), 1), known[mesh], "<u4")], axis=1))
        made.dyes.append(copies["_COLOR_0"][:, :3] * glb.brightest(mesh))
    return {
        "vertices": np.concatenate(made.vertices).tobytes(),
        "indices": np.concatenate(made.indices).tobytes(),
        "parts": np.array(made.parts, "<u4").tobytes(),
        "kinds": b"".join(struct.pack("<12sII", name.split(".")[-1].encode()[:12], first, count) for name, first, count in made.kinds),
        "copies": np.concatenate(made.copies).tobytes(),
        "dyes": np.concatenate([np.full((1, 3), glb.brightest()), *made.dyes]).astype("<f4").tobytes(),
        "cells": b"".join(about + struct.pack("<2I", *spans.get(tile, (0, 0))) for tile, about in cells),
        "material": b"".join(struct.pack("<3fI", *look) for look in made.looks),
        "scans": b"".join(made.scans),
        **town.solids.sections(),
        "places": places_of(town),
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
    town = CITIES[folder.name](folder, None if is_whole else [float(number) for number in sys.argv[4:]])
    town.vehicles = parked(town.vehicles, town.solids)
    sections = convert(town, materials)
    if is_whole:
        picture_of(town).save(Path(sys.argv[4]) / f"{path.stem}.png")
    write(path, sections)
    print({name: f"{len(body) / 1e6:.1f} MB" for name, body in sections.items()})


if __name__ == "__main__":
    main()
