"""Where things are that the game asks the map for: who comes in, what can be driven, and what lies around to be found."""
import struct

import numpy as np
import shapely

GIFTS = 160
# From the middle of something that stands at the kerb to where one can stand beside it.
BESIDE = 2.6
FREE = 0.6


def places_of(vehicles, houses, area):
    vehicles = [one for one in vehicles if area.has((one["x"], one["y"]))[0]]
    plan = np.array([(one["x"], one["y"]) for one in vehicles])

    made = [place("start", 96, 0, 148, 0)]
    made += [place(one["kind"], one["x"], one["z"], one["y"], one["turn"]) for one in vehicles]
    made += [place("gift", x, 0.9, y, 0) for x, y in spread(beside(vehicles, plan, houses), GIFTS * len(plan) // 2000 + 8)]
    return b"".join(made)


def place(name, x, up, y, turn):
    return struct.pack("<3fff12s", x, up, -y, turn, 0, name.encode())


def beside(vehicles, plan, houses):
    """Places in the street next to what stands there, where nothing else is."""
    turns = np.array([one["turn"] for one in vehicles])
    found = plan + BESIDE * np.column_stack([np.cos(turns), np.sin(turns)])
    walls = shapely.STRtree([shapely.Polygon(house["outline"]).buffer(FREE) for house in houses])
    in_wall = np.zeros(len(found), bool)
    in_wall[walls.query(shapely.points(found), predicate="intersects")[0]] = True
    near = shapely.STRtree(shapely.points(plan)).query(shapely.points(found), predicate="dwithin", distance=BESIDE - 0.2)[0]
    in_wall[near] = True
    return found[~in_wall]


def spread(points, count):
    """So many of them, as far from each other as they can be."""
    chosen = [0]
    far = np.linalg.norm(points - points[0], axis=1)
    while len(chosen) < min(count, len(points)):
        chosen.append(int(far.argmax()))
        far = np.minimum(far, np.linalg.norm(points - points[chosen[-1]], axis=1))
    return points[chosen]
