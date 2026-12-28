"""Places in the streets, so many and so near to each other that whoever goes straight from one to the next comes everywhere on foot."""
import numpy as np
import shapely

# The plan is cut into squares with sides of so many metres.
SIDE = 0.5
# Whatever fills some of this height above the street is in the way: a stair is lower, and a beam over the head is higher.
KNEE, HEAD = 0.5, 1.7
# What ends between these heights is ground to walk on, and nobody walks on the bottom of the sea.
LOWEST = -0.3
# How far the middle of a body stays away from walls.
BESIDE = 0.3
# Wide places need few, and narrow lanes many: (how much room there is on all sides, how far they are apart), in metres.
WIDE = ((11.0, 30.0), (5.0, 16.0), (2.0, 9.0), (0.5, 4.5))
# Whoever goes straight on goes no farther than this.
STRAIGHT = 30.0
# Fewer that are linked with nothing else are the rooms of a house.
LEAST = 20


def street_places(solids, middle, reach):
    """(x, y) on the plan."""
    listed, planes = np.concatenate(solids.solids), np.concatenate(solids.planes)
    top, bottom = listed["high"][:, 1], listed["low"][:, 1]
    plan = Plan(middle, reach)
    is_ground = plan.under(listed[(top > LOWEST) & (top <= KNEE)], planes, 0)
    plan.is_full = plan.under(listed[(bottom < HEAD) & (top > KNEE)], planes, BESIDE) | ~is_ground
    chosen = plan.choose()
    first, second = shapely.STRtree(shapely.points(chosen)).query(shapely.points(chosen), predicate="dwithin", distance=STRAIGHT)
    is_new = first < second
    first, second = first[is_new], second[is_new]
    is_free = plan.is_free_between(chosen[first], chosen[second])
    groups = groups_of(len(chosen), first[is_free], second[is_free])
    return chosen[np.bincount(groups)[groups] >= LEAST]


class Plan:
    def __init__(self, middle, reach):
        self.corner = np.array([middle[0] - reach, -middle[1] - reach])
        self.count = int(2 * reach / SIDE)

    def squares(self, places):
        return np.clip(((places - self.corner) / SIDE).astype(int), 0, self.count - 1)

    def under(self, solids, planes, beside):
        """The squares that these solids cover, and what is so near beside them."""
        first, last = self.squares(solids["low"][:, [0, 2]] - beside), self.squares(solids["high"][:, [0, 2]] + beside)
        is_small = (last - first).min(axis=1) < 3
        covered = self.under_boxes(first[is_small], last[is_small])
        for solid, (left, front), (right, back) in zip(solids[~is_small], first[~is_small], last[~is_small]):
            x = self.corner[0] + (np.arange(left, right + 1) + 0.5) * SIDE
            z = self.corner[1] + (np.arange(front, back + 1) + 0.5) * SIDE
            up = np.clip((KNEE + HEAD) / 2, solid["low"][1], solid["high"][1] - 0.01)
            far = np.full((len(z), len(x)), -np.inf, np.float32)
            for normal, distance in planes[solid["first"] : solid["first"] + solid["planes"]]:
                if abs(normal[1]) < 0.9:
                    np.maximum(far, normal[0] * x[None] + normal[2] * z[:, None] + normal[1] * up - distance, out=far)
            covered[front : back + 1, left : right + 1] |= far <= beside
        return covered

    def under_boxes(self, first, last):
        """Every box is 1 at a corner and takes it back at the others, so adding up along both ways fills all at once."""
        marks = np.zeros((self.count + 1, self.count + 1), np.int32)
        for x, z, sign in ((first[:, 0], first[:, 1], 1), (last[:, 0] + 1, first[:, 1], -1), (first[:, 0], last[:, 1] + 1, -1), (last[:, 0] + 1, last[:, 1] + 1, 1)):
            np.add.at(marks, (z, x), sign)
        return marks.cumsum(axis=0).cumsum(axis=1)[:-1, :-1] > 0

    def choose(self):
        """In the middle of every street, the widest first."""
        filled = np.pad(self.is_full, ((1, 0), (1, 0))).astype(np.int32).cumsum(axis=0).cumsum(axis=1)
        chosen, is_near_one = np.zeros((0, 2)), np.zeros_like(self.is_full)
        for room, apart in WIDE:
            # What is freest in each block, and again for whatever is still far from all of them.
            for _ in range(2):
                free = self.with_room(filled, room) & ~is_near_one
                found = self.best_in_blocks(free, filled, room, apart)
                found = found[without_neighbours(found, apart * 0.6)]
                self.mark_near(is_near_one, found, apart * 0.8)
                chosen = np.concatenate([chosen, found])
        return chosen * (1, -1)

    def with_room(self, filled, room):
        """Where a square with so much room on all sides is empty."""
        wide = round(room / SIDE)
        empty = np.zeros_like(self.is_full)
        inner = slice(wide, self.count - wide)
        size = 2 * wide + 1
        sums = filled[size:, size:] - filled[:-size, size:] - filled[size:, :-size] + filled[:-size, :-size]
        empty[inner, inner] = sums == 0
        return empty

    def best_in_blocks(self, free, filled, room, apart):
        z, x = np.nonzero(free)
        wide = int(min(room * 2, apart) / SIDE)
        top, left = np.maximum(z - wide, 0), np.maximum(x - wide, 0)
        bottom, right = np.minimum(z + wide, self.count - 1) + 1, np.minimum(x + wide, self.count - 1) + 1
        in_the_way = filled[bottom, right] - filled[top, right] - filled[bottom, left] + filled[top, left]
        block = (z * SIDE // apart).astype(np.int64) * self.count + (x * SIDE // apart).astype(np.int64)
        order = np.lexsort((in_the_way, block))
        _, first = np.unique(block[order], return_index=True)
        best = order[first]
        best = best[np.argsort(in_the_way[best], kind="stable")]
        return self.corner + (np.column_stack([x[best], z[best]]) + 0.5) * SIDE

    def mark_near(self, is_near, places, reach):
        wide = int(reach / SIDE)
        z, x = np.mgrid[-wide : wide + 1, -wide : wide + 1]
        is_round = x * x + z * z <= wide * wide
        squares = self.squares(places)
        for dx, dz in zip(x[is_round], z[is_round]):
            is_near[np.clip(squares[:, 1] + dz, 0, self.count - 1), np.clip(squares[:, 0] + dx, 0, self.count - 1)] = True

    def is_free_between(self, starts, ends, at_once=200000):
        free = np.ones(len(starts), bool)
        parts = np.linspace(0, 1, int(STRAIGHT / SIDE * 1.5))
        for i in range(0, len(starts), at_once):
            here, way = starts[i : i + at_once] * (1, -1), (ends - starts)[i : i + at_once] * (1, -1)
            for part in parts:
                squares = self.squares(here + way * part)
                free[i : i + at_once] &= ~self.is_full[squares[:, 1], squares[:, 0]]
        return free


def without_neighbours(places, apart):
    """Those before others stay."""
    first, second = shapely.STRtree(shapely.points(places)).query(shapely.points(places), predicate="dwithin", distance=apart)
    kept = np.ones(len(places), bool)
    order = np.argsort(first, kind="stable")
    for one, other in zip(first[order], second[order]):
        if other < one and kept[other]:
            kept[one] = False
    return kept


def groups_of(count, first, second):
    """The same number for all that are linked with each other."""
    group = np.arange(count)
    while True:
        least = np.minimum(group[first], group[second])
        before = group.copy()
        np.minimum.at(group, first, least)
        np.minimum.at(group, second, least)
        group = group[group]
        if (group == before).all():
            return group
