"""A picture of a city from straight above, for the map that people see in a corner of the screen. Up is north."""
import numpy as np
from PIL import Image, ImageDraw

PIXELS = 2048
# Drawn finer than it is kept, so that edges are smooth.
FINER = 2
# How far the picture goes from the middle of the city, for each metre that the land goes. hud/plan.kf has to say the same.
SEEN = 1.25
LAND, STREET, GREEN, RAIL, HOUSE, PUBLIC = (92, 88, 78), (150, 143, 126), (74, 92, 58), (60, 56, 50), (196, 180, 148), (226, 196, 120)
# What comes later lies on what comes before.
COLOURS = {
    "dirt": LAND, "mud": LAND, "rubble": LAND, "checker": LAND, "furrows": GREEN, "grass": GREEN, "lawn": GREEN, "ballast": RAIL,
    "asphalt": STREET, "dusty_street": STREET, "campus_road": STREET, "court": STREET, "small_paving": STREET, "paving": STREET, "marble": STREET, "concrete": STREET,
}


def picture_of(town):
    side = PIXELS * FINER
    picture = Image.new("RGBA", (side, side), (0, 0, 0, 0))
    pen = ImageDraw.Draw(picture)

    def draw(corners, colour):
        """Corners on the plan."""
        shown = ((corners - town.middle) * (1, -1) / (town.reach * SEEN) + 1) * side / 2
        pen.polygon([tuple(corner) for corner in shown], fill=colour)

    ground = {}
    for part in (part for parts in town.ground.values() for part in parts):
        ground.setdefault(part.material, []).append(part.triangles())
    for material, colour in COLOURS.items():
        for triangles in ground.get(material, []):
            for triangle in triangles[triangles[:, :, 1].max(axis=1) > -0.5]:
                draw(triangle[:, [0, 2]] * (1, -1), colour)
    for house in town.houses:
        draw(np.array(house.outline), PUBLIC if house.is_public else HOUSE)
    return picture.resize((PIXELS, PIXELS), Image.LANCZOS)
