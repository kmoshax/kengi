"""What nobody walks through: areas that are extruded, boxes around things, and single triangles of slopes. Everything is a shape without dents."""
import numpy as np
import shapely

STONE, WOOD, METAL, EARTH = 1, 2, 3, 4
SOLID = np.dtype([("low", "<3f4"), ("first", "<u4"), ("high", "<3f4"), ("planes", "<u4"), ("stuff", "<u4")])
PLANE = np.dtype([("normal", "<3f4"), ("far", "<f4")])


class Solids:
    def __init__(self):
        self.solids, self.planes, self.plane_count = [], [], 0

    def add(self, low, high, normals, points, stuff):
        """Many with equally many planes. Each plane goes through one point."""
        count, sides = normals.shape[:2]
        solids = np.zeros(count, SOLID)
        solids["low"], solids["high"], solids["planes"], solids["stuff"] = low, high, sides, stuff
        solids["first"] = self.plane_count + np.arange(count) * sides
        planes = np.zeros(count * sides, PLANE)
        planes["normal"], planes["far"] = normals.reshape(-1, 3), (normals * points).sum(axis=2).ravel()
        self.solids.append(solids)
        self.planes.append(planes)
        self.plane_count += len(planes)

    def add_boxes(self, positions, ways, low, high, stuff):
        """The same box around each of many copies. `ways` are where their x, y and z go, as long as they are large."""
        ways = np.stack(ways, axis=1)
        middle, half = (np.array(low) + high) / 2, (np.array(high) - low) / 2
        centers = positions + np.einsum("i,nij->nj", middle, ways)
        reach = np.einsum("i,nij->nj", half, np.abs(ways))
        out = np.concatenate([ways, -ways], axis=1)
        points = centers[:, None] + np.concatenate([ways * half[None, :, None], -ways * half[None, :, None]], axis=1)
        self.add(centers - reach, centers + reach, out / np.linalg.norm(out, axis=2, keepdims=True), points, stuff)

    def add_area(self, area, low, high, stuff):
        """A flat area seen from above, in x and z, from one height up to another."""
        self.add_pieces(without_dents(area), low, high, stuff)

    def add_pieces(self, pieces, low, high, stuff):
        for piece in pieces:
            following = np.roll(piece, -1, axis=0)
            along = following - piece
            out = np.column_stack([along[:, 1], np.zeros(len(piece)), -along[:, 0]])
            normals = np.vstack([out / np.linalg.norm(out, axis=1, keepdims=True), [[0, 1, 0], [0, -1, 0]]])
            points = np.vstack([np.insert(piece, 1, 0, axis=1), [[0, high, 0], [0, low, 0]]])
            (left, front), (right, back) = piece.min(axis=0), piece.max(axis=0)
            self.add(np.array([[left, low, front]]), np.array([[right, high, back]]), normals[None], points[None], stuff)

    def add_slopes(self, triangles, deep, stuff):
        """Triangles that look up, each with `deep` metres of ground below it."""
        self.add_wedges(triangles, normals_of(triangles), np.array([0.0, -deep, 0.0]), stuff)

    def add_shell(self, triangles, thick, stuff):
        """Triangles that look anywhere, or flat pieces with more corners, each with something behind it."""
        normals = normals_of(triangles)
        self.add_wedges(triangles, normals, -thick * normals[:, None], stuff)

    def add_wedges(self, triangles, normals, way, stuff):
        """What each triangle fills when it is moved along `way`."""
        behind = triangles + way
        back = np.broadcast_to(way / np.linalg.norm(way, axis=-1, keepdims=True), triangles.shape)[:, 0]
        out = np.cross(np.roll(triangles, -1, axis=1) - triangles, np.broadcast_to(back[:, None], triangles.shape))
        out *= np.sign((out * (triangles - triangles.mean(axis=1, keepdims=True))).sum(axis=2, keepdims=True))
        out /= np.maximum(np.linalg.norm(out, axis=2, keepdims=True), 1e-9)
        low, high = np.minimum(triangles, behind).min(axis=1), np.maximum(triangles, behind).max(axis=1)
        lowest = behind[np.arange(len(behind)), (behind * back[:, None]).sum(axis=2).argmax(axis=1)]
        self.add(low, high, np.concatenate([normals[:, None], back[:, None], out], axis=1), np.concatenate([triangles[:, :1], lowest[:, None], triangles], axis=1), stuff)

    def sections(self):
        return {"solids": np.concatenate(self.solids).tobytes(), "faces": np.concatenate(self.planes).tobytes()}


def normals_of(triangles):
    normals = np.cross(triangles[:, 1] - triangles[:, 0], triangles[:, 2] - triangles[:, 0])
    return normals / np.linalg.norm(normals, axis=1, keepdims=True)


def without_dents(area):
    """Cuts an area into pieces without dents, as few as is easily found. Their corners go around against the clock, seen with the second axis up."""
    pieces = []
    for part in shapely.get_parts(shapely.make_valid(area)):
        if part.geom_type != "Polygon" or part.area < 1e-3:
            continue
        triangles = [np.array(piece.exterior.coords)[:3] for piece in shapely.get_parts(shapely.constrained_delaunay_triangles(part)) if piece.area > 1e-5]
        pieces += joined([triangle if turn(*triangle) > 0 else triangle[::-1] for triangle in triangles])
    return pieces


def joined(triangles):
    """Takes away every line between two pieces that together have no dent."""
    pieces = {number: [tuple(corner) for corner in triangle] for number, triangle in enumerate(triangles)}
    owner = {(piece[i], piece[(i + 1) % 3]): number for number, piece in pieces.items() for i in range(3)}
    for edge in sorted(owner, key=lambda edge: -np.hypot(edge[0][0] - edge[1][0], edge[0][1] - edge[1][1])):
        one, other = owner.get(edge), owner.get(edge[::-1])
        if one is None or other is None or one == other:
            continue
        start = pieces[one].index(edge[1])
        begin = pieces[other].index(edge[0])
        whole = pieces[one][start:] + pieces[one][:start]
        rest = pieces[other][begin:] + pieces[other][:begin]
        whole += rest[1:-1]
        if any(turn(whole[i - 2], whole[i - 1], whole[i]) < -1e-6 for i in range(len(whole))):
            continue
        pieces[one] = whole
        del pieces[other], owner[edge], owner[edge[::-1]]
        for i in range(len(rest) - 1):
            if (rest[i], rest[i + 1]) in owner:
                owner[rest[i], rest[i + 1]] = one
    straight = [straightened(piece) for piece in pieces.values()]
    return [piece for piece in straight if len(piece) >= 3]


def straightened(piece):
    """Without corners that lie on a straight side."""
    kept = [piece[i] for i in range(len(piece)) if turn(piece[i - 1], piece[i], piece[(i + 1) % len(piece)]) > 1e-6]
    return np.array(kept)


def turn(a, b, c):
    return (b[0] - a[0]) * (c[1] - b[1]) - (b[1] - a[1]) * (c[0] - b[0])
