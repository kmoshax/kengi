"""A picture of the city from straight above, for the map that people see in a corner of the screen. Up is north."""
import numpy as np
from PIL import Image, ImageDraw

PIXELS = 2048
# Drawn finer than it is kept, so that edges are smooth.
FINER = 2
# How far the picture goes from the middle of the plan. hud/city.kf has to say the same.
REACH = 2600.0
LAND, STREET, GREEN, RAIL, HOUSE, PUBLIC = (92, 88, 78), (150, 143, 126), (74, 92, 58), (60, 56, 50), (196, 180, 148), (226, 196, 120)
COLOURS = {
    "dirt": LAND, "mud": LAND, "rubble": LAND, "furrows": GREEN, "grass": GREEN, "ballast": RAIL,
    "asphalt": STREET, "dusty_street": STREET, "small_paving": STREET, "paving": STREET, "marble": STREET, "concrete": STREET,
}


def picture_of(near, houses):
    side = PIXELS * FINER
    picture = Image.new("RGBA", (side, side), (0, 0, 0, 0))
    pen = ImageDraw.Draw(picture)
    ground = {}
    for name, _, mesh, copies in near.nodes():
        if copies is None and name == "ground":
            for material, vertices, indices in near.parts(mesh):
                ground.setdefault(material, []).append(vertices["position"][indices].reshape(-1, 3, 3))
    for material, colour in COLOURS.items():
        for triangles in ground.get(material, []):
            dry = triangles[triangles[:, :, 1].max(axis=1) > -0.5]
            for corners in on_picture(dry[:, :, 0], -dry[:, :, 2]):
                pen.polygon([tuple(corner) for corner in corners], fill=colour)
    for house in houses:
        x, y = np.array(house["outline"]).T
        pen.polygon([tuple(corner) for corner in on_picture(x, y)], fill=PUBLIC if house.get("title") else HOUSE)
    return picture.resize((PIXELS, PIXELS), Image.LANCZOS)


def on_picture(x, y):
    scale = PIXELS * FINER / (2 * REACH)
    return np.stack([(x + REACH) * scale, (REACH - y) * scale], axis=-1)
