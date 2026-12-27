"""The part of the city that a map is made of."""
import tomllib

import numpy as np


class Area:
    def __init__(self, folder, around=None):
        """`around` is x and y on the plan, and how far the map goes from there. Without it all of the city is there."""
        self.side = tomllib.loads((folder / "edits" / "extent.toml").read_text())["chunk"]
        self.around = around

    def has(self, points):
        """For each x and y on the plan, whether their tile is there."""
        return self.has_tiles(np.floor(np.asarray(points, float).reshape(-1, 2) / self.side))

    def has_tile(self, tile):
        return bool(self.has_tiles(np.array([tile]))[0])

    def has_tiles(self, tiles):
        if self.around is None:
            return np.ones(len(tiles), bool)
        x, y, reach = self.around
        return np.linalg.norm((tiles + 0.5) * self.side - (x, y), axis=1) < reach
