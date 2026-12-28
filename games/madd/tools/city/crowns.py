"""Lets the crown of a tree shine as a whole. Its leaves are flat sheets, and each would shine as one large leaf."""
import numpy as np

LEAVES = ("leaves", "needles", "shoots")
# Lower than this are herbs and flowers, whose leaves all look up.
LOWEST = 1.0
# So much of the way that a sheet looks is left to it.
OWN = 0.45


def as_crowns(parts):
    """The same parts. Leaves look away from the middle of their tree, a little higher than straight outward."""
    for material, vertices, indices in parts:
        height = np.ptp(vertices["position"][:, 1])
        if material in LEAVES and height > LOWEST:
            vertices = vertices.copy()
            middle = vertices["position"].mean(axis=0) - (0, 0.2 * height, 0)
            outward = unit(vertices["position"] - middle)
            own = vertices["normal"] * np.where((vertices["normal"] * outward).sum(axis=1) < 0, -1, 1)[:, None]
            vertices["normal"] = unit(outward + OWN * own)
        yield material, vertices, indices


def unit(ways):
    return ways / np.maximum(np.linalg.norm(ways, axis=1, keepdims=True), 1e-6)
