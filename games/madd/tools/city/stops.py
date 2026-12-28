"""What stops people in a city, and what they stand on."""
from concurrent.futures import ProcessPoolExecutor
from dataclasses import dataclass, field

import numpy as np
import shapely

from glb import ways_of
from solids import EARTH, STONE, without_dents

# Of the sea around a city: how low its ground is, and how far it goes.
SEABED, SEA = -8.0, 4000.0
SQUARE = 100.0
# Pavements and kerbs are a few centimetres higher or lower than each other. All of them are one step.
STEP, LOWEST_STEP, HIGHEST_STEP = 0.14, 0.05, 0.2
# Of the foot of a tree or a lamp so many metres show where its middle is.
FOOT = 0.4


@dataclass
class Stops:
    """How copies stop people. Each word is what a name begins with, and nothing else stops anybody."""
    as_large_as_they_look: tuple = ()
    # Every triangle that is large enough.
    as_they_are: tuple = ()
    # Only a trunk or a pole is in the way: its radius, and which part of the height it has.
    poles: dict = field(default_factory=dict)
    # Of others, the lowest and the highest corner of each box.
    boxes: dict = field(default_factory=dict)
    # What is not of stone.
    stuffs: dict = field(default_factory=dict)

    def boxes_of(self, name, corners):
        low, high = corners.min(axis=0), corners.max(axis=0)
        if name in self.boxes:
            return self.boxes[name]
        for start, (radius, share) in self.poles.items():
            if name.startswith(start):
                foot = corners[corners[:, 1] < low[1] + FOOT]
                x, _, z = (foot.min(axis=0) + foot.max(axis=0)) / 2
                return [((x - radius, low[1], z - radius), (x + radius, low[1] + (high[1] - low[1]) * share, z + radius))]
        return [(low, high)] if name.startswith(self.as_large_as_they_look) else []


def add_ground(solids, parts, has_floor=False):
    """`has_floor` when all of the land is as high as the streets, so that one box is enough for them."""
    triangles = without_slivers(np.concatenate([part.triangles() for part in parts]).astype(np.float64))
    up = np.cross(triangles[:, 1] - triangles[:, 0], triangles[:, 2] - triangles[:, 0])
    up = up[:, 1] / np.linalg.norm(up, axis=1)
    height = triangles[:, 0, 1]
    is_level = (np.ptp(triangles[:, :, 1], axis=1) < 0.01) & (up > 0.5)
    is_base = is_level & (np.abs(height) <= LOWEST_STEP + 1e-3)
    is_step = is_level & ~is_base & (height > 0) & (height <= HIGHEST_STEP)
    if not has_floor:
        add_level(solids, triangles[is_base], -2.0, 0.0)
    add_level(solids, triangles[is_step], -0.2, STEP)
    solids.add_slopes(triangles[(up > 0.3) & ~is_base & ~is_step], 1.0, EARTH)


def add_slab(solids, reach, top, deep, stuff=EARTH):
    solids.add_boxes(np.zeros((1, 3)), [np.eye(3)[[axis]] for axis in range(3)], (-reach, top - deep, -reach), (reach, top, reach), stuff)


def add_shells(solids, parts, smallest, thick, stuff=STONE):
    """What is seen of a building. Only triangles of so many square metres stop anybody, because the rest is ornament."""
    if not parts:
        return
    solids.add_shell(without_slivers(np.concatenate([part.triangles() for part in parts]).astype(np.float64), smallest), thick, stuff)


def add_level(solids, triangles, low, high):
    """In squares, so that no piece reaches across the whole city."""
    middles = triangles[:, :, [0, 2]]
    squares = {}
    first, last = (middles.min(axis=1) // SQUARE).astype(int), (middles.max(axis=1) // SQUARE).astype(int)
    for number, (start, end) in enumerate(zip(first, last)):
        for column in range(start[0], end[0] + 1):
            for row in range(start[1], end[1] + 1):
                squares.setdefault((column, row), []).append(number)
    with ProcessPoolExecutor() as workers:
        for pieces in workers.map(pieces_in, squares, (middles[numbers] for numbers in squares.values()), chunksize=4):
            solids.add_pieces(pieces, low, high, STONE)


def pieces_in(square, triangles):
    column, row = square
    around = shapely.box(column * SQUARE, row * SQUARE, (column + 1) * SQUARE, (row + 1) * SQUARE)
    area = shapely.union_all(shapely.polygons(triangles), grid_size=0.01).buffer(0.03, join_style="mitre").buffer(-0.02, join_style="mitre")
    return without_dents(area.simplify(0.04).intersection(around))


def add_houses(solids, houses):
    """Pairs of an outline on the plan and how high it goes."""
    outlines, tops = zip(*houses)
    with ProcessPoolExecutor() as workers:
        for top, pieces in zip(tops, workers.map(pieces_of_house, outlines, chunksize=200)):
            solids.add_pieces(pieces, -1.0, top, STONE)


def pieces_of_house(outline):
    return without_dents(shapely.make_valid(shapely.Polygon([(x, -y) for x, y in outline])))


def add_copies(solids, glb, nodes, stops, smallest):
    known = {}
    for name, _, mesh, copies in nodes:
        stuff = next((stuff for start, stuff in stops.stuffs.items() if name.startswith(start)), STONE)
        ways = ways_of(copies)
        if name.startswith(stops.as_they_are):
            shape = np.concatenate([part.triangles() for part in glb.parts(mesh)])
            for number, place in enumerate(copies["TRANSLATION"]):
                placed = place + np.einsum("tci,ij->tcj", shape, np.stack([way[number] for way in ways]))
                solids.add_shell(without_slivers(placed.astype(np.float64), smallest), 0.2, stuff)
            continue
        if mesh not in known:
            known[mesh] = stops.boxes_of(name, np.concatenate([part.vertices["position"] for part in glb.parts(mesh)]))
        for low, high in known[mesh]:
            solids.add_boxes(copies["TRANSLATION"].astype(np.float64), ways, low, high, stuff)


def without_slivers(triangles, smallest=0.0005):
    """`smallest` in square metres."""
    doubled = np.linalg.norm(np.cross(triangles[:, 1] - triangles[:, 0], triangles[:, 2] - triangles[:, 0]), axis=1)
    return triangles[doubled > 2 * smallest]
