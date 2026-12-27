"""The part of a city that a map is made of."""
import numpy as np


class Area:
    def __init__(self, side, around=None):
        """`side` is that of a tile. `around` is x and y on the plan, and how far the map goes from there. Without it all of the city is there."""
        self.side, self.around = side, around

    def tiles_at(self, positions):
        return self.tiles_of(positions[:, [0, 2]] * (1, -1))

    def tiles_of(self, points):
        """For each x and y on the plan."""
        return np.floor(np.asarray(points, float).reshape(-1, 2) / self.side).astype(int)

    def has(self, point):
        return bool(self.has_tiles(self.tiles_of(point))[0])

    def has_tile(self, tile):
        return bool(self.has_tiles(np.array([tile]))[0])

    def has_tiles(self, tiles):
        if self.around is None:
            return np.ones(len(tiles), bool)
        x, y, reach = self.around
        return np.linalg.norm((tiles + 0.5) * self.side - (x, y), axis=1) < reach
