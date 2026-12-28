"""Where things are that the game asks the map for: what can be driven, what lies around to be found, and how far the land goes."""
import struct

import numpy as np
import shapely

from streets import street_places

GIFTS = 170
# So many things to be found under the sky, if the city is large enough for them: on each so many square metres of a busy place, beside one of so
# many houses, and on one of so many roofs. As many more as the game can show lie in rooms.
LOOT, BUSY_EACH, HOUSES_EACH, ROOFS_EACH = 3300, 130.0, 3, 5
LOOT_INDOORS = 4100
# How far things lie from walls, and from each other.
FREE, APART = 0.7, 1.2
LOWEST_ROOF, HIGHEST_ROOF = 4.0, 26.0


def places_of(town):
    x, y = town.middle
    made = [place("middle", x, 0, y), place("edge", x + town.reach, 0, y)]
    if town.peace:
        made.append(place("peace", town.peace[0], 0, town.peace[1]))
    made += [place(one.kind, one.x, one.z, one.y, one.turn) for one in town.vehicles]
    streets, roofs = finds(town)
    made += [place("gift", x, 0.9, y) for x, y in spread(streets, min(GIFTS, len(streets) // 12 + 8))]
    lying = [(x, up, y) for (x, y), up in zip(streets, heights_at(streets, town.ground))] + roofs
    choose = np.random.default_rng(5)
    for found, most in ((lying, LOOT), ([(x, up, y) for x, y, up in town.indoors], LOOT_INDOORS)):
        made += [place("loot", *found[number]) for number in sorted(choose.permutation(len(found))[:most])]
    made += [place("way up", x, up, y) for x, y, up in town.ways]
    corners = street_places(town.solids, town.middle, town.reach)
    made += [place("street", x, up + 0.9, y) for (x, y), up in zip(corners, heights_at(corners, town.ground))]
    return b"".join(made)


def place(name, x, up, y, turn=0.0):
    return struct.pack("<3fff12s", x, up, -y, turn, 0, name.encode())


def finds(town):
    """(x, y) of things on the ground, and (x, up, y) of those on roofs."""
    choose = np.random.default_rng(3)
    outlines = [shapely.make_valid(shapely.Polygon(house.outline)) for house in town.houses]
    walls = shapely.STRtree([outline.buffer(FREE) for outline in outlines])
    ground = []
    for area in town.busy:
        west, south, east, north = area.bounds
        points = choose.uniform((west, south), (east, north), (max(3, int((east - west) * (north - south) / BUSY_EACH)), 2))
        ground.append(points[shapely.contains_xy(area.buffer(-1.0), points)])
    for outline in outlines[::HOUSES_EACH]:
        rim = outline.buffer(FREE + 0.5).exterior if outline.geom_type == "Polygon" else None
        if rim:
            ground.append(shapely.get_coordinates(rim.interpolate(choose.random(), normalized=True)))
    ground = np.concatenate(ground) if ground else np.zeros((0, 2))
    is_free = np.ones(len(ground), bool)
    is_free[walls.query(shapely.points(ground), predicate="intersects")[0]] = False
    ground = apart(ground[is_free])

    standing = shapely.STRtree(shapely.points(np.concatenate([node.copies["TRANSLATION"][:, [0, 2]] * (1, -1) for node in town.copies if node.name.startswith("rooftop")] or [np.zeros((0, 2))])))
    roofs = []
    for house, outline in list(zip(town.houses, outlines))[1::ROOFS_EACH]:
        inner = outline.buffer(-1.0)
        if not house.top or not LOWEST_ROOF < house.top < HIGHEST_ROOF or inner.area < 8:
            continue
        west, south, east, north = inner.bounds
        for x, y in choose.uniform((west, south), (east, north), (12, 2)):
            if shapely.contains_xy(inner, x, y) and not len(standing.query(shapely.Point(x, y), predicate="dwithin", distance=1.9)):
                roofs.append((x, house.top, y))
                break
    return ground, roofs


def heights_at(points, ground):
    """How high the ground is there: a lawn or a pavement is higher than a street."""
    corners = np.concatenate([part.vertices["position"][part.indices].reshape(-1, 3, 3) for parts in ground.values() for part in parts])
    triangles = shapely.STRtree(shapely.polygons(corners[:, :, [0, 2]] * (1, -1)))
    points_hit, found = triangles.query(shapely.points(points), predicate="intersects")
    heights = np.zeros(len(points))
    np.maximum.at(heights, points_hit, corners[found, :, 1].mean(axis=1))
    return heights


def apart(points):
    """Without those that would lie on another."""
    pairs = shapely.STRtree(shapely.points(points)).query(shapely.points(points), predicate="dwithin", distance=APART)
    kept = np.ones(len(points), bool)
    kept[pairs[0][pairs[0] > pairs[1]]] = False
    return points[kept]


def spread(points, count):
    """So many of them, as far from each other as they can be."""
    chosen = [0]
    far = np.linalg.norm(points - points[0], axis=1)
    while len(chosen) < min(count, len(points)):
        chosen.append(int(far.argmax()))
        far = np.minimum(far, np.linalg.norm(points - points[chosen[-1]], axis=1))
    return points[chosen]
