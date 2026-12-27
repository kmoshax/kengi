"""Where things are that the game asks the map for: what can be driven, what lies around to be found, and how far the land goes."""
import struct

import numpy as np
import shapely

GIFTS = 160
# From the middle of something that stands at the kerb to where one can stand beside it.
BESIDE = 2.6
FREE = 0.6


def places_of(town):
    x, y = town.middle
    made = [place("middle", x, 0, y), place("edge", x + town.reach, 0, y)]
    if town.peace:
        made.append(place("peace", town.peace[0], 0, town.peace[1]))
    made += [place(one.kind, one.x, one.z, one.y, one.turn) for one in town.vehicles]
    made += [place("gift", x, 0.9, y) for x, y in spread(beside(town.vehicles, town.houses), GIFTS * len(town.vehicles) // 2000 + 8)]
    return b"".join(made)


def place(name, x, up, y, turn=0.0):
    return struct.pack("<3fff12s", x, up, -y, turn, 0, name.encode())


def beside(vehicles, houses):
    """Places in the street next to what stands there, where nothing else is."""
    plan = np.array([(one.x, one.y) for one in vehicles])
    turns = np.array([one.turn for one in vehicles])
    found = plan + BESIDE * np.column_stack([np.cos(turns), np.sin(turns)])
    walls = shapely.STRtree([shapely.Polygon(house.outline).buffer(FREE) for house in houses])
    is_taken = np.zeros(len(found), bool)
    is_taken[walls.query(shapely.points(found), predicate="intersects")[0]] = True
    is_taken[shapely.STRtree(shapely.points(plan)).query(shapely.points(found), predicate="dwithin", distance=BESIDE - 0.2)[0]] = True
    return found[~is_taken]


def spread(points, count):
    """So many of them, as far from each other as they can be."""
    chosen = [0]
    far = np.linalg.norm(points - points[0], axis=1)
    while len(chosen) < min(count, len(points)):
        chosen.append(int(far.argmax()))
        far = np.minimum(far, np.linalg.norm(points - points[chosen[-1]], axis=1))
    return points[chosen]
