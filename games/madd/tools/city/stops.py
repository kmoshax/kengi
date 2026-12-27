"""What stops people in this city, and what they stand on."""
import json
from concurrent.futures import ProcessPoolExecutor

import numpy as np
import shapely

from solids import EARTH, METAL, STONE, WOOD, Solids, without_dents

SEABED = -8.0
# Of what is as detailed as a mosque only triangles of so many square metres stop anybody. The rest is ornament.
SMALLEST = 0.3
SQUARE = 100.0
# Pavements and kerbs are a few centimetres higher or lower than each other. All of them are one step.
STEP, LOWEST_STEP, HIGHEST_STEP = 0.14, 0.05, 0.2
LOOSE = ("water", "marks", "sand_edge")

BALCONY_FLOOR = ((-1.4, -0.15, 0.0), (1.4, 0.0, 1.1))
BALCONY_FRONT = ((-1.4, 0.0, 1.0), (1.4, 1.0, 1.1))
# Boxes for copies that are not simply as large as they look.
BOXES = {
    "facade.balcony_iron": [BALCONY_FLOOR],
    "facade.balcony_solid": [BALCONY_FLOOR, BALCONY_FRONT],
    "facade.balcony_washing": [BALCONY_FLOOR, BALCONY_FRONT],
    "facade.balcony_round": [BALCONY_FLOOR, BALCONY_FRONT],
    "facade.balcony_curtain": [BALCONY_FLOOR, BALCONY_FRONT],
    "rooftop.shade_roof_blue": [((-2.0, 2.3, -1.5), (2.0, 2.45, 1.5))],
    "rooftop.shade_roof_reed": [((-2.0, 2.4, -1.7), (2.0, 2.55, 1.7))],
}
# Those of which only a trunk or a pole is in the way: its radius, and which part of the height it has.
POLES = {
    "plants.date_palm": (0.22, 0.75), "plants.fan_palm": (0.2, 0.8), "plants.casuarina": (0.2, 0.8), "plants.willow": (0.25, 0.5),
    "plants.ficus": (0.2, 0.45), "plants.street_tree": (0.14, 0.45), "corniche.lamp": (0.11, 1.0), "corniche.garden_lamp": (0.08, 1.0),
    "market.electric_pole": (0.16, 1.0), "market.umbrella": (0.04, 0.9),
}
AS_LARGE_AS_THEY_LOOK = (
    "facade.balcony_closed", "rooftop.stair_room", "rooftop.water_tank", "rooftop.pigeon_tower", "rooftop.chicken_coop", "rooftop.brick_pile",
    "shops.", "corniche.balustrade", "corniche.railing", "corniche.river_wall", "corniche.marble", "corniche.martyrs", "corniche.vase", "corniche.mooring",
    "street.bench", "street.rocks", "station.signal_box", "boats.", "vehicles.", "market.basin", "market.bread", "market.crate_stack", "market.garbage",
    "market.handcart", "market.stall", "market.washing_machines", "market.melon",
)
AS_THEY_ARE = ("station.footbridge", "station.station_building", "corniche.river_steps", "corniche.landing_stage")
STUFF = {"plants": WOOD, "market": WOOD, "boats": WOOD, "vehicles": METAL, "corniche.lamp": METAL, "rooftop.water_tank": METAL}


def solids_of(near, houses):
    solids = Solids()
    add_ground(solids, near)
    add_houses(solids, json.loads(houses.read_text()))
    add_copies(solids, near)
    return solids.sections()


def add_ground(solids, near):
    level, steps, slopes, shells = [], [], [], []
    for name, _, mesh, copies in near.nodes():
        if copies is not None or name not in ("ground", "landmark"):
            continue
        for material, vertices, indices in near.parts(mesh):
            triangles = without_slivers(vertices["position"][indices].reshape(-1, 3, 3).astype(np.float64))
            if material in LOOSE:
                continue
            if name == "landmark":
                shells.append(triangles)
                continue
            up = np.cross(triangles[:, 1] - triangles[:, 0], triangles[:, 2] - triangles[:, 0])
            up = up[:, 1] / np.linalg.norm(up, axis=1)
            is_level = (np.ptp(triangles[:, :, 1], axis=1) < 0.01) & (up > 0.5)
            height = triangles[:, 0, 1]
            is_base = is_level & (np.abs(height) <= LOWEST_STEP + 1e-3)
            is_step = is_level & ~is_base & (height > 0) & (height <= HIGHEST_STEP)
            level.append(triangles[is_base])
            steps.append(triangles[is_step])
            slopes.append(triangles[(up > 0.3) & ~is_base & ~is_step])
    add_level(solids, np.concatenate(level), -2.0, 0.0)
    add_level(solids, np.concatenate(steps), -0.2, STEP)
    solids.add_slopes(np.concatenate(slopes), 1.0, EARTH)
    solids.add_shell(without_slivers(np.concatenate(shells), SMALLEST), 0.25, STONE)

    reach = 4000.0
    solids.add_boxes(np.zeros((1, 3)), [np.eye(3)[[axis]] for axis in range(3)], (-reach, SEABED - 10, -reach), (reach, SEABED, reach), EARTH)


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
    with ProcessPoolExecutor() as workers:
        for house, pieces in zip(houses, workers.map(pieces_of_house, houses, chunksize=200)):
            solids.add_pieces(pieces, -1.0, house["top"], STONE)


def pieces_of_house(house):
    return without_dents(shapely.make_valid(shapely.Polygon([(x, -y) for x, y in house["outline"]])))


def add_copies(solids, near):
    known = {}
    for name, _, mesh, copies in near.nodes():
        if copies is None:
            continue
        if mesh not in known:
            known[mesh] = boxes_of(name, near, mesh)
        stuff = next((stuff for start, stuff in STUFF.items() if name.startswith(start)), STONE)
        ways = [way * copies["SCALE"] for way in near.turned(copies["ROTATION"])]
        if name.startswith(AS_THEY_ARE):
            shape = np.concatenate([vertices["position"][indices].reshape(-1, 3, 3) for _, vertices, indices in near.parts(mesh)])
            for number, place in enumerate(copies["TRANSLATION"]):
                placed = place + np.einsum("tci,ij->tcj", shape, np.stack([way[number] for way in ways]))
                solids.add_shell(without_slivers(placed.astype(np.float64), SMALLEST), 0.2, stuff)
            continue
        for low, high in known[mesh]:
            solids.add_boxes(copies["TRANSLATION"].astype(np.float64), ways, low, high, stuff)


def boxes_of(name, near, mesh):
    if name in BOXES:
        return BOXES[name]
    corners = np.concatenate([vertices["position"] for _, vertices, _ in near.parts(mesh)])
    low, high = corners.min(axis=0), corners.max(axis=0)
    for start, (radius, share) in POLES.items():
        if name.startswith(start):
            foot = corners[corners[:, 1] < low[1] + 0.4]
            x, _, z = (foot.min(axis=0) + foot.max(axis=0)) / 2
            return [((x - radius, low[1], z - radius), (x + radius, low[1] + (high[1] - low[1]) * share, z + radius))]
    return [(low, high)] if name.startswith(AS_LARGE_AS_THEY_LOOK) else []


def without_slivers(triangles, smallest=0.0005):
    """`smallest` in square metres."""
    doubled = np.linalg.norm(np.cross(triangles[:, 1] - triangles[:, 0], triangles[:, 2] - triangles[:, 0]), axis=1)
    return triangles[doubled > 2 * smallest]
