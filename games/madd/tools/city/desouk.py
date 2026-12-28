"""Desouk: desouk.glb has every detail, desouk_far.glb has bare houses, and the outlines of all houses and the vehicles are in .json files."""
import json
import tomllib

import shapely

from area import Area
from glb import Glb, laid_down
from solids import EARTH, METAL, WOOD
from stops import SEA, SEABED, Stops, add_copies, add_ground, add_houses, add_shells, add_slab
from town import House, Town, Vehicle, add

# Of what is as detailed as a mosque only triangles of so many square metres stop anybody.
SMALLEST = 0.3
LOOSE = ("water", "marks", "sand_edge")

BALCONY_FLOOR = ((-1.4, -0.15, 0.0), (1.4, 0.0, 1.1))
BALCONY_FRONT = ((-1.4, 0.0, 1.0), (1.4, 1.0, 1.1))
WALLED_BALCONIES = ("straight_panels", "straight_slats", "angled_panels", "angled_balusters", "round_bands", "round_slats", "round_balusters", "bare_brick")
STOPS = Stops(
    boxes={
        **{f"balcony.{name}": [BALCONY_FLOOR] for name in ("straight_iron", "straight_belly")},
        **{f"balcony.{name}": [BALCONY_FLOOR, BALCONY_FRONT] for name in WALLED_BALCONIES},
        "rooftop.shade_roof_blue": [((-2.0, 2.3, -1.5), (2.0, 2.45, 1.5))],
        "rooftop.shade_roof_reed": [((-2.0, 2.4, -1.7), (2.0, 2.55, 1.7))],
    },
    poles={
        "plants.date_palm": (0.22, 0.75), "plants.fan_palm": (0.2, 0.8), "plants.casuarina": (0.2, 0.8), "plants.willow": (0.25, 0.5),
        "plants.ficus": (0.2, 0.45), "plants.street_tree": (0.14, 0.45), "corniche.lamp": (0.11, 1.0), "school.flagpole": (0.06, 1.0), "school.basket": (0.08, 1.0), "corniche.garden_lamp": (0.08, 1.0),
        "market.electric_pole": (0.16, 1.0), "market.umbrella": (0.04, 0.9),
    },
    as_large_as_they_look=(
        "balcony.closed_in", "rooftop.stair_room", "rooftop.water_tank", "rooftop.pigeon_tower", "rooftop.chicken_coop", "rooftop.brick_pile",
        "shops.", "corniche.balustrade", "corniche.railing", "corniche.river_wall", "corniche.marble", "corniche.martyrs", "zewail.", "corniche.vase", "corniche.mooring",
        "street.bench", "street.rocks", "station.signal_box", "boats.", "vehicles.", "market.basin", "market.bread", "market.crate_stack", "market.garbage",
        "market.handcart", "market.stall", "market.washing_machines", "market.melon",
    ),
    as_they_are=("station.footbridge", "station.station_building", "corniche.river_steps", "corniche.landing_stage"),
    stuffs={"plants": WOOD, "market": WOOD, "boats": WOOD, "vehicles": METAL, "corniche.lamp": METAL, "rooftop.water_tank": METAL},
)


def read(folder, around):
    area = Area(tomllib.loads((folder / "edits" / "extent.toml").read_text())["chunk"], around)
    near, far = Glb(folder / "desouk.glb", area), Glb(folder / "desouk_far.glb", area)
    town = Town([near, far], middle=(420, 260), reach=2100, peace=(225, 225), fine_ground=("kerb", "marks", "sand_edge", "steel", "marble"))

    for node in near.nodes():
        if node.copies:
            town.copies.append(node)
        elif node.name == "landmark":
            town.always += near.parts(node.mesh)
        elif node.name == "ground":
            add(town.ground, node.tile, [part for part in near.parts(node.mesh) if part.material != "water"])
        elif node.name in ("city", "wires", "yard"):
            add(town.near, node.tile, near.parts(node.mesh))
    for node in far.nodes():
        add(town.far, node.tile, laid_down(far.parts(node.mesh), node.copies) if node.copies else far.parts(node.mesh))

    houses = [house for house in json.loads((folder / "houses.json").read_text()) if area.has(house["outline"][0])]
    town.houses = [House(house["outline"], bool(house.get("title")), house["top"]) for house in houses]
    town.busy = [shapely.Polygon(outline) for outline in json.loads((folder / "busy.json").read_text()) if area.has(outline[0])]
    vehicles = [one for one in json.loads((folder / "vehicles.json").read_text()) if area.has((one["x"], one["y"]))]
    town.vehicles = [Vehicle(one["kind"], one["x"], one["y"], one["z"], one["turn"]) for one in vehicles]

    add_ground(town.solids, [part for parts in town.ground.values() for part in parts if part.material not in LOOSE])
    add_shells(town.solids, [part for part in town.always if part.material not in LOOSE], SMALLEST, 0.25)
    add_shells(town.solids, [part for node in near.nodes() if node.name == "yard" for part in near.parts(node.mesh) if part.material not in LOOSE], SMALLEST, 0.12)
    add_slab(town.solids, SEA, SEABED, 10.0, EARTH)
    add_houses(town.solids, [(house["outline"], house["top"]) for house in houses])
    add_copies(town.solids, near, town.copies, STOPS, SMALLEST)
    return town
