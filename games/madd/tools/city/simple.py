"""What a copy looks like from far away: a few triangles in its own colours."""
from functools import cache

import numpy as np
from PIL import Image

from glb import VERTEX, Part

# A material without pictures, so that the colours of corners are all there is to see.
PLAIN = "paint"
WOODEN = ("bark", "palm_bark")
# Leaves have shade between them, and light comes through at their edge.
SHADE, FULL = 0.75, 0.85
TRUNK = 0.2


def window_of(parts):
    """One pane in front of all of it."""
    low, high = ends_of(parts)
    glass = max(parts, key=lambda part: areas_of(part).sum())
    corners = np.array([(low[0], low[1], high[2]), (high[0], low[1], high[2]), (high[0], high[1], high[2]), (low[0], high[1], high[2])])
    return [flat(glass.material, corners[[[0, 1, 2], [0, 2, 3]]], glass.vertices["color"].mean(axis=0))]


def tree_of(glb, parts):
    """A ball that reaches as far as the leaves on each side, on a stick."""
    wood = [part for part in parts if part.material in WOODEN]
    leaves = [part for part in parts if part.material not in WOODEN + (PLAIN,)]
    made = [ball_around(np.concatenate([part.vertices["position"] for part in leaves]), color_of(glb, leaves) * SHADE)]
    if wood:
        low, high = ends_of(wood)
        middle = (ends_of(parts)[0] + ends_of(parts)[1]) / 2
        made.append(box((middle[0] - TRUNK, low[1], middle[2] - TRUNK), (middle[0] + TRUNK, high[1], middle[2] + TRUNK), color_of(glb, wood)))
    return made


def box_of(glb, parts):
    return [box(*ends_of(parts), color_of(glb, parts))]


def ends_of(parts):
    return np.min([part.vertices["position"].min(axis=0) for part in parts], axis=0), np.max([part.vertices["position"].max(axis=0) for part in parts], axis=0)


def areas_of(part):
    a, b, c = part.triangles().transpose(1, 0, 2)
    return np.linalg.norm(np.cross(b - a, c - a), axis=1) / 2


def color_of(glb, parts):
    """The average of all that is seen of them, as numbers of a corner."""
    seen, area = np.zeros(4), 0
    for part in parts:
        areas = areas_of(part)
        corners = part.vertices["color"][part.indices].reshape(-1, 3, 4).mean(axis=1)
        path, _ = glb.picture_of(glb.materials[part.material])
        tint = glb.materials[part.material]["pbrMetallicRoughness"]["baseColorFactor"][:3]
        seen += (corners * areas[:, None]).sum(axis=0) * np.append(np.multiply(tint, average_of(path) if path else 1), 1)
        area += areas.sum()
    return seen / area


@cache
def average_of(path):
    """Of where something is, as light."""
    with Image.open(path) as picture:
        pixels = np.asarray(picture.convert("RGBA").resize((128, 128)), float) / 255
    return tuple((pixels[..., :3] ** 2.2 * pixels[..., 3:]).sum(axis=(0, 1)) / pixels[..., 3].sum())


def ball_around(points, color):
    middle = (points.min(axis=0) + points.max(axis=0)) / 2
    ways = ball() / np.linalg.norm(ball(), axis=2, keepdims=True)
    reach = (ways @ (points - middle).T).max(axis=2) * FULL
    part = flat(PLAIN, middle + ways * reach[..., None], color)
    part.vertices["normal"] = ways.reshape(-1, 3)
    return part


def ball():
    """32 triangles around the middle, all seen from outside."""
    sides = np.array([(x, y, z) for x in (1, -1) for y in (1, -1) for z in (1, -1)])
    made = []
    for x, y, z in sides:
        a, b, c = np.array([(x, 0, 0), (0, y, 0), (0, 0, z)][:: x * y * z], float)
        ab, bc, ca = (a + b) / 2, (b + c) / 2, (c + a) / 2
        made += [(a, ab, ca), (ab, b, bc), (ca, bc, c), (ab, bc, ca)]
    return np.array(made)


def box(low, high, color):
    """Without a floor."""
    (x, y, z), (right, top, front) = low, high
    corners = np.array([(x, y, z), (right, y, z), (right, y, front), (x, y, front), (x, top, z), (right, top, z), (right, top, front), (x, top, front)])
    sides = [(3, 2, 6, 7), (2, 1, 5, 6), (1, 0, 4, 5), (0, 3, 7, 4), (7, 6, 5, 4)]
    return flat(PLAIN, corners[[[side[i] for i in triangle] for side in sides for triangle in ((0, 1, 2), (0, 2, 3))]], color)


def flat(material, triangles, color):
    vertices = np.zeros(triangles.shape[0] * 3, VERTEX)
    vertices["position"] = triangles.reshape(-1, 3)
    normals = np.cross(triangles[:, 1] - triangles[:, 0], triangles[:, 2] - triangles[:, 0])
    vertices["normal"] = np.repeat(normals / np.linalg.norm(normals, axis=1, keepdims=True), 3, axis=0)
    vertices["color"] = np.clip(np.round(color), 0, 255)
    return Part(material, vertices, np.arange(len(vertices), dtype=np.uint32))
