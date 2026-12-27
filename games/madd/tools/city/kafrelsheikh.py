"""Kafrelsheikh University: all is in campus.glb, and buildings.json knows which building is which. What is seen from far away is made here."""
import json

import numpy as np
import shapely

from area import Area
from glb import Glb, Part, laid_down, ways_of
from simple import areas_of, box_of, flat, tree_of, window_of
from solids import METAL, WOOD
from stops import SEA, SEABED, Stops, add_copies, add_ground, add_shells, add_slab
from town import House, Town, Vehicle, add

TILE = 128.0
# The sea is all around here. So far from the middle the ground of the file ends, then the land, and then its slope down to the seabed.
STREETS, LAND, SHORE = 1000.0, 1040.0, 1100.0
SAND = (52, 47, 38)
# Of what one can walk into, steps of stairs stop feet as well.
SMALLEST, SMALLEST_STEP = 0.3, 0.05
# From far away nobody sees what has fewer square metres.
SMALLEST_FAR = 0.3
LOWEST_ROOF = 2.5

LOOSE = ("rubber", "iron", "steel", "cloth", "paint", "road_paint")
WINDOWS = ("campus_windows.", "special_windows.", "windows_")
TREES = ("plants.", "campus.washingtonia", "campus.cypress", "campus_life.straight_tree")
BLOCKS = ("campus.wall_bay", "rooftop.stair_room", "rooftop.water_tank", "campus_life.low_hedge", "site.cabin", "site.shed")
KINDS = {
    "vehicles.hatchback": "saloon", "vehicles.sedan": "saloon", "vehicles.microbus": "microbus", "vehicles.suzuki_van": "microbus",
    "vehicles.pickup": "pickup", "vehicles.tuktuk": "tuktuk", "vehicles.motorbike": "motorcycle",
}
STOPS = Stops(
    poles={
        "plants.date_palm": (0.22, 0.75), "plants.casuarina": (0.2, 0.8), "plants.ficus": (0.2, 0.45), "plants.street_tree": (0.14, 0.45),
        "campus.washingtonia": (0.25, 0.85), "campus.cypress": (0.3, 0.8), "campus_life.straight_tree": (0.25, 0.85), "campus.lamp": (0.1, 1.0),
        "campus.floodlight": (0.15, 1.0), "campus.flagpole": (0.06, 1.0), "campus.banner_pole": (0.05, 1.0), "campus.basketball_hoop": (0.1, 1.0),
        "campus.cafe_umbrella": (0.04, 0.9), "market.electric_pole": (0.16, 1.0),
    },
    as_large_as_they_look=(
        *WINDOWS, "campus.bench", "campus.cafe_table", "campus.court_bench", "campus.court_fence", "campus.fence", "campus.litter_bin", "campus.topiary",
        "campus.wall_bay", "campus_life.concrete_block", "campus_life.flower_tub", "campus_life.long_tub", "campus_life.low_hedge", "campus_life.notice_board",
        "indoors.lecture_bench", "indoors.teacher_desk", "indoors.waiting_seats", "market.garbage_bin", "market.kiosk", "market.transformer", "plants.hedge",
        "rooftop.brick_pile", "rooftop.skylight", "rooftop.stair_room", "rooftop.water_tank", "site.block_pallets", "site.cabin", "site.pipes", "site.steel_bars",
    ),
    as_they_are=(
        "campus.handball_goal", "campus.shelter", "campus_life.shade_roof", "rooftop.shade_roof",
        "site.earth_heap", "site.pavilion", "site.rubble_heap", "site.sand_heap", "site.shed",
    ),
    stuffs={"plants": WOOD, "indoors": WOOD, "campus.lamp": METAL, "campus.fence_bay": METAL, "campus.court_fence": METAL, "rooftop.water_tank": METAL, "site.cabin": METAL, "site.shed": METAL},
)


def read(folder, around):
    glb = Glb(folder / "campus.glb", Area(TILE, around))
    about = json.loads((folder / "buildings.json").read_text())
    can_enter = {part for one in about if one["enter"] for part in outlines_of(one)}
    town = Town([glb], middle=(16, -12), reach=650, fine_ground=(*LOOSE, "small_paving"))

    solid = {True: [], False: []}
    for node in glb.nodes():
        name, tile, mesh, copies = node
        layer, _, title = name.partition(".")
        if layer == "far":
            continue
        if name in KINDS:
            town.vehicles += vehicles_of(KINDS[name], copies)
        elif copies:
            town.copies.append(node)
            add(town.far, tile, laid_down(from_afar(glb, name, mesh), copies))
        elif layer in ("ground", "around"):
            add(town.ground, tile, glb.parts(mesh))
        else:
            parts = list(glb.parts(mesh))
            add(town.near, tile, parts)
            solid[layer == "inside" or title in can_enter] += [part for part in parts if part.material != "smoked_glass"]
            if layer != "inside":
                add(town.far, tile, [without_small(part) for part in parts])
            if layer == "houses":
                town.houses += [House(outline) for outline in roofs_of(parts)]
    town.houses += [House(outline, is_public=True) for one in about for outline in outlines_of(one).values()]

    town.always = shore()
    ground = [part for parts in town.ground.values() for part in parts if part.material not in LOOSE]
    add_ground(town.solids, ground + town.always, has_floor=True)
    add_slab(town.solids, LAND, 0.0, 2.0)
    add_slab(town.solids, SEA, SEABED, 10.0)
    add_shells(town.solids, solid[True], SMALLEST_STEP, 0.12)
    add_shells(town.solids, solid[False], SMALLEST, 0.25)
    add_copies(town.solids, glb, town.copies, STOPS, SMALLEST)
    return town


def outlines_of(building):
    return building.get("outlines") or {building["name"]: building["outline"]}


def shore():
    """Around the ground of the file, and a little lower than its edge."""
    made = []
    for inner, outer, top, bottom in ((STREETS, LAND, -0.02, -0.02), (LAND, SHORE, -0.02, SEABED)):
        for turn in range(4):
            right, back = np.array([(1, 0), (0, 1), (-1, 0), (0, -1)])[[turn, (turn + 1) % 4]]
            places = [(outer * back - outer * right, bottom), (outer * back + outer * right, bottom), (inner * back + inner * right, top), (inner * back - inner * right, top)]
            corners = np.array([(x, height, z) for (x, z), height in places])
            part = flat("dirt", corners[[[0, 1, 2], [0, 2, 3]]], (*SAND, 255))
            part.vertices["uv"] = part.vertices["position"][:, [0, 2]]
            made.append(part)
    return made


def vehicles_of(kind, copies):
    """Their files look along x."""
    ahead = ways_of(copies)[0]
    turns = np.arctan2(-ahead[:, 0], -ahead[:, 2])
    return [Vehicle(kind, float(x), float(-z), float(y), float(turn)) for (x, y, z), turn in zip(copies["TRANSLATION"], turns)]


def from_afar(glb, name, mesh):
    parts = list(glb.parts(mesh))
    if name.startswith(WINDOWS):
        return window_of(parts)
    if name.startswith(TREES):
        return tree_of(glb, parts)
    return box_of(glb, parts) if name.startswith(BLOCKS) else []


def without_small(part):
    return Part(part.material, part.vertices, part.indices.reshape(-1, 3)[areas_of(part) > SMALLEST_FAR].ravel())


def roofs_of(parts):
    """The outlines of all houses among them, seen from above."""
    triangles = np.concatenate([part.triangles() for part in parts]).astype(float)
    is_roof = (triangles[:, :, 1].min(axis=1) > LOWEST_ROOF) & (np.cross(triangles[:, 1] - triangles[:, 0], triangles[:, 2] - triangles[:, 0])[:, 1] > 0.1)
    area = shapely.union_all(shapely.polygons(triangles[is_roof][:, :, [0, 2]] * (1, -1)), grid_size=0.01)
    return [list(part.simplify(0.1).exterior.coords)[:-1] for part in shapely.get_parts(area) if part.geom_type == "Polygon" and part.area > 4]
