"""Takes what is parked out of walls, trees and each other. Whoever drew the city only saw that it looked right."""
from dataclasses import replace

import numpy as np
import shapely

# Of the blocks in vehicle/kinds.kf: how wide and long all of them are together, how far ahead their middle is, and how high they go.
SIZES = {
    "saloon": (1.62, 4.06, 0.0, 1.37), "microbus": (1.72, 4.84, 0.0, 2.03), "pickup": (1.7, 4.7, 0.0, 1.58),
    "tuktuk": (1.24, 2.55, -0.02, 1.68), "motorcycle": (0.36, 1.75, 0.0, 1.03),
}
# Kerbs and ramps are lower than its body.
LOWEST = 0.35
# In metres. Between it and a wall there is a little air, and further away it would no longer stand where somebody has seen it.
AIR, FURTHEST = 0.04, 1.2
STEPS = np.arange(-FURTHEST, FURTHEST + 0.01, 0.15)
MOVES = np.array(sorted(((aside, ahead) for aside in STEPS for ahead in STEPS), key=lambda move: np.hypot(*move)))


def parked(vehicles, solids):
    """All that find a place, each as near as possible to where it was."""
    shapes, planes = np.concatenate(solids.solids), np.concatenate(solids.planes)
    walls = shapely.STRtree(shapely.box(shapes["low"][:, 0], -shapes["high"][:, 2], shapes["high"][:, 0], -shapes["low"][:, 2]))
    ground = shapely.STRtree([shapely.Point(one.x, one.y) for one in vehicles])
    kept = {}
    for number, one in enumerate(vehicles):
        near = walls.query(shapely.Point(one.x, one.y).buffer(4))
        near = near[(shapes["high"][near, 1] > one.z + LOWEST) & (shapes["low"][near, 1] < one.z + SIZES[one.kind][3])]
        beside = [outline_of(kept[other]) for other in ground.query(shapely.Point(one.x, one.y).buffer(8)) if other in kept]
        around = [(shapes["low"][wall], shapes["high"][wall], planes[shapes["first"][wall]:][:shapes["planes"][wall]]) for wall in near]
        for move in MOVES:
            moved = replace(one, x=one.x + float(move @ ways_of(one)[:, 0]), y=one.y + float(move @ ways_of(one)[:, 1]))
            outline = outline_of(moved)
            if not any(outline.intersects(other) for other in beside) and not any(touches(moved, *wall) for wall in around):
                kept[number] = moved
                break
    return list(kept.values())


def ways_of(one):
    """To its right and ahead, on the plan."""
    return np.array([(np.cos(one.turn), np.sin(one.turn)), (-np.sin(one.turn), np.cos(one.turn))])


def corners_of(one):
    wide, long, ahead, _ = SIZES[one.kind]
    aside, along = wide / 2 + AIR, long / 2 + AIR
    return (one.x, one.y) + np.array([(-aside, ahead - along), (aside, ahead - along), (aside, ahead + along), (-aside, ahead + along)]) @ ways_of(one)


def outline_of(one):
    return shapely.Polygon(corners_of(one))


def touches(one, low, high, planes):
    """Whether no plane is between them: neither one of the wall nor one of the vehicle."""
    plan = corners_of(one)
    corners = np.array([(x, up, -y) for x, y in plan for up in (one.z + LOWEST, one.z + SIZES[one.kind][3])])
    if (corners.min(axis=0) >= high).any() or (corners.max(axis=0) <= low).any():
        return False
    if (corners @ planes["normal"].T >= planes["far"]).all(axis=0).any():
        return False
    wall = np.array([(low[0], -low[2]), (high[0], -low[2]), (high[0], -high[2]), (low[0], -high[2])]) @ ways_of(one).T
    own = plan @ ways_of(one).T
    return (wall.min(axis=0) < own.max(axis=0)).all() and (wall.max(axis=0) > own.min(axis=0)).all()
