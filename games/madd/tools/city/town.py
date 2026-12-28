"""What a map is made of, whatever the files look like that it comes from. desouk.py and kafrelsheikh.py each read one of these."""
from dataclasses import dataclass, field

from glb import Glb
from solids import Solids


@dataclass
class House:
    # Corners on the plan, x to the east and y to the north.
    outline: list
    is_public: bool = False
    # How high its roof is, if that is known.
    top: float = 0.0


@dataclass
class Vehicle:
    # As the game calls it.
    kind: str
    x: float
    y: float
    # Of the ground under it.
    z: float
    # Which way it looks: 0 is north, and more goes on to the west.
    turn: float


@dataclass
class Town:
    # Where the materials of all parts are.
    files: list[Glb]
    # Places on the plan: the middle, how far the land goes from there, and where nobody fights.
    middle: tuple
    reach: float
    peace: tuple | None = None

    # Lists of `Part`. This is seen from everywhere.
    always: list = field(default_factory=list)
    # The rest is there for each tile: the ground, and what stands on it for whoever is near and for whoever is far away.
    ground: dict = field(default_factory=dict)
    near: dict = field(default_factory=dict)
    far: dict = field(default_factory=dict)
    # Lists of `Node`, which only those who are near see.
    copies: list = field(default_factory=list)
    # Materials of the ground that nobody sees from far away.
    fine_ground: tuple = ()

    solids: Solids = field(default_factory=Solids)
    houses: list[House] = field(default_factory=list)
    vehicles: list[Vehicle] = field(default_factory=list)
    # Areas on the plan where people come together, and where more lies around: schools, a stadium, stops of buses.
    busy: list = field(default_factory=list)
    # Places in rooms where something may lie: x, y and how high.
    indoors: list = field(default_factory=list)
    # From streets through houses up to roofs, one after the other. Each begins lower than the one before has ended.
    ways: list = field(default_factory=list)


def add(tiles, tile, parts):
    tiles.setdefault(tile, []).extend(parts)
