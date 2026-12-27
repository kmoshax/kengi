"""The ground as it is seen from far away: without kerbs and lines, and with the fewest triangles that cover the same."""
from concurrent.futures import ProcessPoolExecutor

import numpy as np
import shapely

from glb import Part

# Nobody sees from far away where an edge is a hand away from its place.
CLOSE_ENOUGH = 0.25


def lighter(tiles, left_out):
    """The same tiles with less in each. A tile is a list of `Part`, and `left_out` are materials."""
    tiles = {tile: [part for part in parts if part.material not in left_out] for tile, parts in tiles.items()}
    with ProcessPoolExecutor() as workers:
        return dict(zip(tiles, workers.map(lighter_tile, tiles.values(), chunksize=4)))


def lighter_tile(parts):
    made = []
    for material, vertices, indices in parts:
        corners = vertices[indices].reshape(-1, 3)
        place = corners["position"]
        up = np.cross(place[:, 1] - place[:, 0], place[:, 2] - place[:, 0])
        doubled = np.linalg.norm(up, axis=1)
        looks_up = up[:, 1] > 0.5 * doubled
        is_level = looks_up & (np.ptp(place[:, :, 1], axis=1) < 0.01)
        is_even = (np.ptp(corners["color"][:, :, 0].astype(int), axis=1) == 0)
        as_they_are = corners[looks_up & ~(is_level & is_even) & (doubled > 0.2)].ravel()
        if len(as_they_are):
            made.append(Part(material, as_they_are, np.arange(len(as_they_are), dtype=np.uint32)))

        level = corners[is_level & is_even & (doubled > 1e-4)]
        looks = np.column_stack([np.round(level["position"][:, 0, 1] * 20), level["color"][:, 0]]).astype(int)
        for look in np.unique(looks, axis=0):
            same = level[(looks == look).all(axis=1)]
            joined = joined_level(same)
            if len(joined):
                made.append(Part(material, joined, np.arange(len(joined), dtype=np.uint32)))
    return made


def joined_level(corners):
    outlines = shapely.polygons(corners["position"][:, :, [0, 2]].astype(np.float64))
    area = shapely.union_all(outlines, grid_size=0.01).buffer(0.02, join_style="mitre").simplify(CLOSE_ENOUGH)
    parts = [part for part in shapely.get_parts(area) if part.geom_type == "Polygon" and part.area > 1]
    if not parts:
        return corners[:0].ravel()
    triangles = shapely.get_parts(shapely.constrained_delaunay_triangles(np.array(parts)))
    triangles = shapely.get_parts(triangles) if triangles[0].geom_type != "Polygon" else triangles
    flat = shapely.get_coordinates(triangles).reshape(-1, 4, 2)[:, :3]
    one, other = flat[:, 1] - flat[:, 0], flat[:, 2] - flat[:, 0]
    across = one[:, 0] * other[:, 1] - one[:, 1] * other[:, 0]
    flat[across > 0] = flat[across > 0][:, ::-1]
    flat = flat.reshape(-1, 2)

    made = np.zeros(len(flat), corners.dtype)
    made[:] = corners[0, 0]
    made["position"][:, 0], made["position"][:, 2] = flat[:, 0], flat[:, 1]
    known = corners.ravel()
    middle = known["position"][:, [0, 2]].mean(axis=0)
    way = np.linalg.lstsq(np.column_stack([known["position"][:, [0, 2]] - middle, np.ones(len(known))]), known["uv"], rcond=None)[0]
    made["uv"] = np.column_stack([flat - middle, np.ones(len(flat))]) @ way
    return made
