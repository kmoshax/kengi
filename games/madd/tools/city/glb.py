"""Reads what a map needs out of a .glb file. See https://registry.khronos.org/glTF/specs/2.0/glTF-2.0.html

Nodes are named after what they show, and those that belong to one tile end with its column and its row. Whatever stands somewhere more than
once is a copy."""
import json
import re
import struct
from functools import cache
from typing import NamedTuple

import numpy as np
from PIL import Image

VERTEX = np.dtype([("position", "<3f4"), ("color", "u1", 4), ("normal", "<3f4"), ("joints", "u1", 4), ("uv", "<2f4"), ("weights", "u1", 4), ("open", "<u4")])
NUMBERS = {5120: np.int8, 5121: np.uint8, 5122: np.int16, 5123: np.uint16, 5125: np.uint32, 5126: np.float32}
WIDTHS = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}
TILE = re.compile(r"(.+)[._](-?\d+)_(-?\d+)")


class Node(NamedTuple):
    name: str
    tile: tuple
    mesh: int
    # Where each copy is and how it is turned, large and dyed. None for what is there once.
    copies: dict | None


class Part(NamedTuple):
    material: str
    vertices: np.ndarray
    indices: np.ndarray

    def triangles(self):
        return self.vertices["position"][self.indices].reshape(-1, 3, 3)


class Glb:
    def __init__(self, path, area):
        self.area, self.folder = area, path.parent
        raw = path.read_bytes()
        length = struct.unpack_from("<I", raw, 12)[0]
        self.about = json.loads(raw[20:20 + length])
        self.bytes = memoryview(raw)[28 + length:]
        self.materials = {material["name"]: material for material in self.about["materials"]}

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
        """Those of the area. Copies come in one node for each tile."""
        for node in self.about["nodes"]:
            copies = node.get("extensions", {}).get("EXT_mesh_gpu_instancing")
            copies = copies and {key: self.read(at) for key, at in copies["attributes"].items()}
            named = TILE.fullmatch(node["name"])
            if named:
                found = [Node(named[1], (int(named[2]), int(named[3])), node["mesh"], copies)]
            elif copies:
                tiles = self.area.tiles_at(copies["TRANSLATION"])
                found = [Node(node["name"], tuple(tile), node["mesh"], {key: rows[(tiles == tile).all(axis=1)] for key, rows in copies.items()}) for tile in np.unique(tiles, axis=0).tolist()]
            else:
                found = [Node(node["name"], tuple(self.area.tiles_at(self.middle(node["mesh"])[None])[0].tolist()), node["mesh"], None)]
            yield from (one for one in found if self.area.has_tile(one.tile))

    def middle(self, mesh):
        ends = [self.about["accessors"][part["attributes"]["POSITION"]] for part in self.about["meshes"][mesh]["primitives"]]
        return (np.min([end["min"] for end in ends], axis=0) + np.max([end["max"] for end in ends], axis=0)) / 2

    def parts(self, mesh):
        for part in self.about["meshes"][mesh]["primitives"]:
            at, material = part["attributes"], self.about["materials"][part["material"]]
            position = self.read(at["POSITION"])
            made = np.zeros(len(position), VERTEX)
            made["position"], made["normal"] = position, self.read(at["NORMAL"])
            if "TEXCOORD_0" in at:
                made["uv"] = self.read(at["TEXCOORD_0"]) * self.metres(material)
            made["color"] = np.clip(np.round(self.read(at["COLOR_0"]) * 255), 0, 255) if "COLOR_0" in at else 255 // self.brightest(mesh)
            yield Part(material["name"], made, self.read(part["indices"]).ravel().astype(np.uint32))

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

    def brightest(self, mesh=0):
        """What all colours of its corners are divided by."""
        return int(self.about["meshes"][mesh].get("extras", {}).get("color_room", 1))


@cache
def size_of(path):
    with Image.open(path) as picture:
        return picture.size


def ways_of(copies):
    """Where the x, y and z of each copy go, as long as it is large."""
    x, y, z, w = copies["ROTATION"].T
    right = np.stack([1 - 2 * (y * y + z * z), 2 * (x * y + z * w), 2 * (x * z - y * w)], 1)
    up = np.stack([2 * (x * y - z * w), 1 - 2 * (x * x + z * z), 2 * (y * z + x * w)], 1)
    back = np.stack([2 * (x * z + y * w), 2 * (y * z - x * w), 1 - 2 * (x * x + y * y)], 1)
    return [way * copies["SCALE"] for way in (right, up, back)]


def laid_down(parts, copies):
    """The triangles of all copies where they stand."""
    ways = np.stack(ways_of(copies), axis=1)
    straight = ways / np.linalg.norm(ways, axis=2, keepdims=True)
    count = len(ways)
    for material, vertices, indices in parts:
        made = np.tile(vertices, (count, 1))
        made["position"] = copies["TRANSLATION"][:, None] + np.einsum("vi,nij->nvj", vertices["position"], ways)
        made["normal"] = np.einsum("vi,nij->nvj", vertices["normal"], straight)
        made["color"][:, :, :3] = np.clip(vertices["color"][None, :, :3] * copies["_COLOR_0"][:, None, :3], 0, 255)
        yield Part(material, made.ravel(), (indices + np.arange(count, dtype=np.uint32)[:, None] * len(vertices)).ravel())
