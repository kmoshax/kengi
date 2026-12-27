"""Every piece of an Egyptian Maadi, which is an AKM. Numbers are millimetres, read off photographs of the real thing and checked against what is
written about it: 870 long, 378 from sight to sight, sights 48.5 above the barrel."""
import math

import bpy

from forms import (across, along, between, block, curve, hill, pin, place, plate, ring_of, rings, round_edges, rounded, slab, swept, turned,
                   without)

SIGHTS = 48.5
NOTCH = 457
# To the right, ahead and above: where a magazine hooks into the front of its hole, and what the trigger turns around.
MAGAZINE_HOOK = (0, 441, -14)
TRIGGER_AXIS = (0, 329, -20)
# The middle of an empty case. It lies behind everything else, so that nothing throws a shadow on it.
EMPTY_CASE = (0, -200, 0)


def stock():
    form = [
        # ahead, below, above, half as wide, how square
        (4, -95.5, -3.5, 16.5, 3.4), (30, -88, -2.5, 17.5, 3.0), (83, -76, -2.5, 17.5, 2.8), (125, -65, -2.5, 17, 2.6), (150, -59, -3.5, 16.5, 2.5),
        (170, -54, -7.5, 16, 2.5), (190, -50, -5, 15.6, 2.7), (212, -45, 1, 15.4, 3.4), (228, -41, 5.5, 15.2, 4.5), (233, -40, 6, 15.2, 5),
    ]
    steps = [4, 12, 30, 50, 70, 90, 110, 125, 138, 150, 160, 170, 180, 190, 201, 212, 221, 228, 233]
    loops = []
    for ahead in steps:
        low, high, half_wide, power = between(form, ahead)
        loops.append([(x, ahead, z) for x, z in rounded(half_wide, low, high, power, 32)])
    return [round_edges(rings("stock", loops), 0.8, 1)]


def grip():
    form = [
        # its back and its front, half as wide, how square
        ((253, -29), (306, -29), 14, 6), ((255, -40), (304, -41), 14, 4), ((257.5, -50), (299, -56), 13.4, 2.8), ((255, -60), (295.5, -66), 13.6, 2.6),
        ((250.5, -76), (290.5, -83), 14.2, 2.6), ((245.5, -94), (285, -101), 14.8, 2.7), ((240, -112), (279.5, -119), 15, 2.8),
        ((239, -118.5), (277.5, -127), 14.6, 2.8), ((241.5, -122.5), (274.5, -131), 12.8, 2.8), ((247, -126), (269, -132), 8.5, 2.6),
    ]
    return [round_edges(rings("grip", [across(back, front, half_wide * 1.1, power, 28) for back, front, half_wide, power in form]), 0.8, 1)]


def lower_handguard():
    form = [(484, -23, 17.2, 4), (490, -29, 17.6, 3.6), (499, -32.5, 18, 3.2), (510, -29.5, 18.4, 3), (523, -24, 19, 3), (634, -21.5, 17.2, 3)]
    steps = [484, 487, 491, 495, 499, 504, 510, 516, 523, 534, 545, 556, 570, 584, 597, 608, 619, 634]
    loops = []
    for ahead in steps:
        low, half_wide, power = between(form, ahead)
        half_wide += 3.6 * hill(ahead, 574, 46, 0.55)
        loops.append([(x, ahead, min(z, 14)) for x, z in rounded(half_wide, low, 19, power, 32)])
    return [round_edges(rings("lower handguard", loops), 0.9, 1)]


def upper_handguard():
    steps = [(537, 15.4), (541, 16), (560, 16.4), (584, 16.5), (610, 16.4), (628, 16), (632, 15.4)]
    loops = [[(x, ahead, max(z, 17)) for x, z in rounded(half_wide, 9, 39.5 + (half_wide - 16.4) * 0.7, 2.3, 30)] for ahead, half_wide in steps]
    return [round_edges(rings("upper handguard", loops), 0.8, 1)]


def butt_plate():
    loops = [[(x, ahead, z) for x, z in rounded(half_wide, low, high, 3.2, 28)]
             for ahead, half_wide, low, high in ((0, 14.8, -93, -5.5), (1.2, 17, -96, -3), (4.4, 17.2, -96.4, -2.8))]
    door = pin("butt door", (0, 0), 8.5, (0, 1), 20)
    door.data.transform(turned_to_back(-42))
    screws = [turned("butt screw", [(-0.7, 2.4), (-0.4, 3.2), (1, 3.4)], 12, above) for above in (-16, -80)]
    return [round_edges(rings("butt plate", loops), 0.5, 1), round_edges(door, 0.25, 1), *[round_edges(screw, 0) for screw in screws]]


def turned_to_back(above):
    """What looks to the right looks behind, a little out of the end of the stock."""
    from mathutils import Matrix
    return Matrix.Translation(place(0, 0.4, above)) @ Matrix.Rotation(-math.pi / 2, 4, "Z")


def tang():
    strap = plate("tang", [(204, -1.2), (209, 1.4), (222, 5.6), (234, 8), (234, 5), (222, 2), (206, -3)], 12)
    screws = []
    for ahead, above in ((212, 2.2), (226, 6.2)):
        # It lies in a round hollow that is a little wider, where dirt gathers.
        hollow = pin("hollow", (0, 0), 3.4, (-0.1, 3), 24)
        screw = without(pin("tang screw", (0, 0), 2.7, (-0.6, 0.15), 20, 0.45), block("slot", (-0.1, 2), (-4, 4), (-0.45, 0.45)))
        for part in (hollow, screw):
            part.data.transform(turned_up(ahead, above))
        strap = without(strap, hollow)
        screws.append(screw)
    return [round_edges(strap, 0.3, 1), *[round_edges(screw, 0) for screw in screws]]


def turned_up(ahead, above):
    """What looks to the right looks up, out of the tang."""
    from mathutils import Matrix
    return Matrix.Translation(place(0, ahead, above)) @ Matrix.Rotation(math.radians(18), 4, "X") @ Matrix.Rotation(-math.pi / 2, 4, "Y")


def receiver():
    form = [(232, -30, 15.4), (238, -30, 15.6), (300, -27.5, 15.6), (376, -25, 15.7), (446, -23, 15.7), (484, -21.5, 15.7)]
    loops = []
    for ahead, low, half_wide in form:
        round_ = 2.2
        half = [(half_wide - round_, low), (half_wide - round_ * 0.29, low + round_ * 0.29), (half_wide, low + round_), (half_wide, 7)]
        loops.append([(x, ahead, z) for x, z in half] + [(-x, ahead, z) for x, z in reversed(half)])
    body = rings("receiver", loops)

    dimples = [oval("dimple", (412, -14), 10.5, 4, (side * 14.8, side * 18)) for side in (1, -1)]
    # Above the front there is an opening between the two sides, in which the bolt runs.
    bed = block("bed", (-12.6, 12.6), (262, 463), (4.4, 12))
    return [round_edges(without(body, *dimples, bed), 0.5, 1)]


def oval(name, middle, half_long, half_high, right):
    angles = [2 * math.pi * side / 20 for side in range(20)]
    flat = half_long - half_high
    outline = [(middle[0] + half_high * math.cos(a) + math.copysign(flat, math.cos(a)), middle[1] + half_high * math.sin(a)) for a in angles]
    return plate(name, outline, abs(right[1] - right[0]), sum(right) / 2)


def rivets():
    large = [(255, 2.5), (278, -10), (375, -10), (433, -14), (464, 1.5), (480, 1.5), (256, -20), (471, -12)]
    small = [(353, -7), (359, -16), (331, -17), (416, -3)]
    made = []
    for side in (1, -1):
        for radius, dome, places in ((3.0, 1.3, large), (2.0, 0.7, small)):
            made += [round_edges(pin("rivet", spot, radius, (side * 15.4, side * 15.8), 12, side * dome), 0) for spot in places]
    return made


COVER_RIBS = [(279, 2.6), (316, 3), (352, 2.6), (384, 2.6), (417, 2.6), (452, 3)]


def cover():
    """The dust cover, a sheet of one millimetre that is bent over the bolt."""
    def arch(ahead, thinner):
        back = min(max((ahead - 237) / 24, 0), 1)
        back = math.sin(back * math.pi / 2) ** 0.8
        raised = max([1.1 * hill(ahead, middle, half_wide, 0.45) for middle, half_wide in COVER_RIBS] + [0])
        radius = 14.4 - thinner
        top = 9.5 + (33 - 9.5) * (0.16 + 0.84 * back) - thinner
        corners = [(radius, 6.4)]
        for step in range(15):
            angle = math.pi * step / 14
            # The ribs go over its top and end before its sides do.
            rise = raised * min(max((math.sin(angle) - 0.12) * 3, 0), 1)
            shoulder = min(top - 0.5, 18.5)
            corners.append(((radius + rise) * math.cos(angle) * (0.9 + 0.1 * back), ahead, shoulder + (top - shoulder + rise) * math.sin(angle)))
        corners.append((-radius, 6.4))
        return [corner if len(corner) == 3 else (corner[0] * (0.9 + 0.1 * back), ahead, corner[1]) for corner in corners]

    steps = [237, 239.5, 243, 247.5, 253, 258, 262]
    for middle, half_wide in COVER_RIBS:
        steps += [middle - half_wide, middle - half_wide * 0.45, middle + half_wide * 0.45, middle + half_wide]
    steps += [300, 334, 368, 400, 433, 462]
    steps = sorted({step for step in steps if step <= 462})
    loops = [arch(ahead, 0) + arch(ahead, 1.0)[::-1] for ahead in steps]
    shell = rings("cover", loops)

    window = plate("window", [(385, 6), (385, 22), (387, 25.6), (391, 27.4), (468, 27.4), (468, 6)], 14, 15)
    way = plate("way of the handle", [(322, 5), (322, 11.4), (325, 13.6), (390, 13.6), (390, 5)], 8, 15)
    shell = without(shell, window, way)
    button = block("button", (-4.4, 4.4), (233.6, 246), (12.5, 21))
    wall = block("back wall", (-12.4, 12.4), (234.4, 241), (4, 13))
    lip = [plate("lip", [(250, 10.6), (252, 9.4), (310, 9.4), (312, 10.6), (312, 13), (310, 14.2), (252, 14.2), (250, 13)], 1.6, side * 14.4) for side in (1, -1)]
    return [round_edges(shell, 0.35, 1, 50), round_edges(button, 0.8, 1), round_edges(wall, 0.8, 1), *[round_edges(one, 0.6, 1) for one in lip]]


def selector():
    """Down, where it may shoot."""
    lean = math.radians(-9)
    middle = (293, -3)

    def leaned(points):
        return [(middle[0] + x * math.cos(lean) - y * math.sin(lean), middle[1] + x * math.sin(lean) + y * math.cos(lean)) for x, y in points]

    disc = [(8 * math.cos(math.radians(a)), 8 * math.sin(math.radians(a))) for a in range(40, 325, 19)]
    arm = plate("selector", leaned(disc + [(22, -5.4), (74, -2.4), (99, -1.6), (99, 6.2), (74, 6.6), (22, 7.2)]), 1.3, 17.1)
    rib = plate("selector rib", leaned([(10, -0.8), (14, -2.2), (78, 0.4), (82, 2.2), (78, 4), (14, 3), (10, 1.8)]), 1.2, 18)
    finger = plate("selector finger", leaned([(88, -1.4), (99, -1.6), (99, 6.2), (88, 6.4)]), 4.6, 18.8)
    axis = pin("selector axis", middle, 4.6, (16, 18.6), 18, 1.0)
    stub = pin("selector stub", middle, 4.2, (-15.4, -16.6), 16, -0.4)
    return [round_edges(arm, 0.4, 1), round_edges(rib, 0.5, 1), round_edges(finger, 0.6, 1), round_edges(axis, 0.3, 1), round_edges(stub, 0)]


def trigger_guard():
    path = curve([(0, 305, -29.6), (0, 309, -36), (0, 309.5, -54), (0, 313, -62), (0, 322, -64.4), (0, 345, -64.4), (0, 360, -62.5), (0, 362, -58)], 3)
    strip = [(-6.4, -0.8), (6.4, -0.8), (6.4, 0.8), (-6.4, 0.8)]
    house = plate("catch house", [(359, -24), (359, -57), (364, -60), (377, -58), (378.5, -48), (376, -40), (377, -24)], 13)
    catch = swept("catch", curve([(0, 368, -50), (0, 371, -60), (0, 373.5, -67), (0, 372.5, -72)], 3), [(-5, -1), (5, -1), (5, 1), (-5, 1)])
    axle = pin("catch axle", (368, -48), 2, (-7.6, 7.6), 10)
    plate_ = block("guard plate", (-8.5, 8.5), (300, 380), (-30.5, -24))
    return [round_edges(swept("guard", path, strip), 0.4, 1), round_edges(house, 0.7, 1), round_edges(catch, 0.4, 1), round_edges(axle, 0.3, 1),
            round_edges(plate_, 0.5, 1)]


def trigger():
    path = curve([(0, 329, -20), (0, 325.5, -33), (0, 325, -41), (0, 328, -49), (0, 334.5, -56)], 4)
    return [round_edges(swept("trigger", path, lambda part: ring_of(3.6 - 0.5 * part, 3.2 - 1.6 * part, 12)), 0)]


def rear_sight():
    base = plate("sight base", [(464, 6), (464, 27), (470, 31), (482, 32), (500, 34), (516, 34), (526, 31), (527, 8), (520, 4), (484, 4)], 23)
    ears = [plate("sight ear", [(470, 30), (474, 34.5), (486, 35.5), (497, 40), (503, 46.5), (508, 48.2), (513, 46), (516, 40), (520, 33), (520, 28), (470, 28)],
                  3.4, side * 9.4) for side in (1, -1)]
    axle = pin("sight axle", (508, 43), 2.1, (-11.6, 11.6), 12)
    leaf = plate("leaf", [(460, 42.6), (460, 45.4), (509, 44.8), (509, 41.8)], 13)
    slider = plate("slider", [(466, 40.6), (466, 47.2), (467, 48), (474, 47.8), (475, 47), (475, 40.4)], 16)
    buttons = [pin("slider button", (470.5, 43.8), 4.4, (side * 7.6, side * 14), 18, side * 0.5) for side in (1, -1)]

    # The post stands in this notch, and as high as its two corners.
    half, deep = 1.35, 2.7
    notch = [(-half, SIGHTS - deep + half * 0.6), (-half * 0.6, SIGHTS - deep), (half * 0.6, SIGHTS - deep), (half, SIGHTS - deep + half * 0.6)]
    blade = slab("blade", [(-9, 41), (9, 41), (9, 46.4), (7.4, SIGHTS), (half, SIGHTS), *reversed(notch), (-half, SIGHTS), (-7.4, SIGHTS), (-9, 46.4)],
                 (NOTCH - 1.4, NOTCH + 3.4))

    lever = plate("handguard lever", [(500, 24), (505, 26.4), (513, 33), (516, 36), (521, 47), (526, 46), (527, 41), (525, 35), (519, 30), (508, 23.4), (502, 21.6)],
                  2.2, 13)
    lever_axis = pin("lever axis", (521, 41), 5.4, (10, 14.8), 18, 0.8)
    return [round_edges(base, 0.9, 1), *[round_edges(ear, 0.7, 1) for ear in ears], round_edges(axle, 0.4, 1), round_edges(leaf, 0.4, 1),
            round_edges(slider, 0.6, 1), *[round_edges(button, 0.4, 1) for button in buttons], round_edges(blade, 0.18, 1), round_edges(lever, 0.5, 1),
            round_edges(lever_axis, 0.4, 1)]


def handguard_metal():
    collars = [turned("collar", [(at, 14.4), (at + 0.8, 15.6), (at + 5.4, 15.6), (at + 6.2, 14.4)], 26, 23.4) for at in (530.5, 632.6)]
    cap = rings("cap", [[(x, ahead, min(z, 14.6)) for x, z in rounded(17.9 + more, -22.2 - more, 19, 3, 30)]
                        for ahead, more in ((631.5, 0), (640, 0), (642, -1.4))])
    lever = pin("cap lever", (637, -12), 3.2, (17, 20.4), 14, 0.8)
    loop = sling_loop((-19.5, 637, -9), (-31, 639, -26))
    return [*[round_edges(collar, 0.3, 1) for collar in collars], round_edges(cap, 0.7, 1), round_edges(lever, 0.3, 1), *loop]


def sling_loop(top, bottom, half_long=9):
    """A bent wire that a sling goes through."""
    (x, a, z), (u, b, w) = top, bottom
    path = [(x, a - half_long * 0.3, z), (x, a + half_long * 0.3, z), ((x + u) / 2, a + half_long, (z + w) / 2), (u, b + half_long * 0.8, w),
            (u, b - half_long * 0.8, w), ((x + u) / 2, a - half_long, (z + w) / 2), (x, a - half_long * 0.3, z)]
    return [round_edges(swept("sling loop", curve(path, 4), ring_of(1.5, sides=8), upright=(1, 0, 0.3)), 0)]


def rear_loop():
    foot = block("loop foot", (-5, 5), (47, 66), (-85, -79))
    wire = curve([(-6, 56, -83), (-10, 56, -90), (-9, 56, -98), (0, 56, -100), (9, 56, -98), (10, 56, -90), (6, 56, -83)], 4)
    return [round_edges(foot, 0.8, 1), round_edges(swept("rear loop", wire, ring_of(1.6, sides=8), upright=(0, 1, 0)), 0)]


def gas_works():
    tube = turned("gas tube", [(520, 9), (640, 9), (640.5, 10.4), (646, 10.4), (646.5, 8.7), (688, 8.7), (688.5, 9.8), (693, 9.8)], 24, 23.4)
    chamber = turned("gas chamber", [(691, 10.2), (691.6, 10.8), (708, 10.8), (716, 10.2)], 24, 23.4)
    web = plate("gas web", [(700, 26), (706, 34), (714, 34), (717, 29), (722, 22), (729, 16), (737, 11.6), (744, 10), (744, -2), (714, -2), (712, 6), (707, 12), (700, 16)], 13)
    band = turned("gas band", [(713.5, 10), (714.2, 10.8), (743.4, 10.8), (744, 10)], 24)
    lug = plate("gas lug", [(730, -6), (731, -17), (742, -17), (743.5, -15), (743.5, -6)], 8)
    return [round_edges(tube, 0.25, 1), round_edges(chamber, 0.3, 1), round_edges(web, 1.6, 2), round_edges(band, 0.3, 1), round_edges(lug, 0.7, 1)]


def barrel():
    tube = turned("barrel", [(470, 9), (640, 8.4), (700, 7.5), (842, 7.3)], 24)
    rod = turned("rod", [(636, 2.4), (815, 2.4), (816, 3.2), (824, 3.2), (825.5, 2)], 12, -13)
    return [round_edges(tube, 0), round_edges(rod, 0)]


def front_sight():
    band = turned("front band", [(814.4, 10), (815, 10.8), (837, 10.8), (837.6, 10)], 24)
    lug = plate("front lug", [(815, -6), (815, -15), (817, -17.4), (835, -17.4), (837, -15), (837, -6)], 9)

    def behind(above):
        return 816.5 + max(above - 8, 0) * 0.17

    # Seen by who aims: two ears that bend around the post.
    half = [(0, 37.4), (2.4, 38), (4.6, 39.8), (5.9, 43), (6.3, 47), (5.9, 51.5), (5.5, 53.6), (7.6, 54), (8.7, 50), (9, 45.5), (8.6, 40), (7.4, 35), (6.6, 28), (6.6, 6)]
    outline = half + [(-x, z) for x, z in reversed(half[1:])]
    tower = slab("tower", outline, (behind, 836.4))
    hole = oval_block("tower hole", (827.6, 18.5), 5.4, 5.6)
    tower = without(tower, hole)
    drum = turned("post drum", [(823, 1), (823.2, 3.6), (834.4, 3.6), (834.6, 1)], 14, 34)
    post = pin_up("post", (0, 829.5), [(33, 1.9), (40.6, 1.9), (41.4, 1.1), (SIGHTS - 0.2, 1.0), (SIGHTS, 0.86)], 12)
    return [round_edges(band, 0.3, 1), round_edges(lug, 0.7, 1), round_edges(tower, 0.5, 2, 28), round_edges(drum, 0.3, 1), round_edges(post, 0)]


def oval_block(name, middle, half_long, half_high):
    corners = [(half_long, half_high * 0.5), (half_long * 0.6, half_high), (-half_long * 0.6, half_high), (-half_long * 0.85, half_high * 0.5),
               (-half_long, -half_high * 0.5), (-half_long * 0.7, -half_high), (half_long * 0.6, -half_high), (half_long, -half_high * 0.5)]
    return plate(name, [(middle[0] + x, middle[1] + z) for x, z in corners], 40)


def pin_up(name, middle, profile, sides):
    angles = [2 * math.pi * side / sides for side in range(sides)]
    right, ahead = middle
    return rings(name, [[(right + radius * math.cos(a), ahead + radius * math.sin(a), above) for a in angles] for above, radius in profile])


def muzzle():
    collar = turned("muzzle collar", [(837.4, 8), (838, 8.6), (841, 8.6), (841.6, 7.8)], 24)
    brake = turned("brake", [(841.6, 8.6), (842.4, 9.4), (870, 9.4)], 28)
    bore = turned("bore", [(850, 5), (880, 6.6)], 20)
    cut = plate("slant", [(852, 20), (857, 5), (871.5, -6.5), (890, -6.5), (890, 20)], 40)
    pin_ = pin("brake pin", (839.6, -9), 1.6, (-2, 2), 10)
    return [round_edges(collar, 0.3, 1), round_edges(without(brake, bore, cut), 0.35, 1), round_edges(pin_, 0)]


def bolt():
    """Everything that goes back with a shot."""
    carrier = slab("carrier", [(11.4, 5.4), (12.6, 9), (12.6, 14), (11.6, 19), (8.6, 24.6), (4, 27.8), (-4, 27.8), (-8.6, 24.6), (-11.6, 19), (-12.6, 14), (-12.6, 9), (-11.4, 5.4)],
                   (318, 474))
    # The bolt itself lies in it, and looks out of the window.
    cut = plate("bolt bed", [(394, 4), (394, 17.4), (446, 17.4), (449, 14), (449, 4)], 10, 11)
    carrier = without(carrier, cut)
    head = turned("bolt head", [(372, 6.4), (440, 6.4), (440.6, 7.6), (462, 7.6)], 20, 10.6, 4)
    path = curve([(9, 459, 15.4), (17, 459, 15.2), (23.5, 458.2, 15.6), (28, 456.6, 18), (30.4, 455, 22.6)], 4)
    handle = swept("handle", path, lambda part: ring_of(4.7 - 0.8 * math.sin(part * math.pi) - 0.9 * part, 5.8 - 1.4 * part, 14), upright=(0, 1, 0.05))
    return [round_edges(carrier, 0.8, 1), round_edges(head, 0.3, 1), round_edges(handle, 0.6, 1)]


BACK = [(383, -8), (384.6, -25), (389, -53), (397, -80), (417, -125), (449, -162), (485, -194)]
FRONT = [(440.6, -14), (442, -25), (449.5, -57), (470, -94), (494, -120), (517.5, -143)]


def magazine_loop(back, front, ribs, wider=0):
    """Its section from the back to the front, with four long ribs on each side."""
    half = [(0, 0), (0, 4.6), (0.05, 7.4), (0.09, 11.6)]
    for middle in (0.2, 0.36, 0.52, 0.68):
        half += [(middle - 0.055, 11.9), (middle - 0.03, 11.9 + 1.5 * ribs), (middle + 0.03, 11.9 + 1.5 * ribs), (middle + 0.055, 11.9)]
    half += [(0.79, 11.9), (0.815, 11.9 - 1.1 * ribs), (0.95, 11.9 - 1.1 * ribs), (0.985, 9.6), (1, 7)]
    corners = []
    for part, half_wide in half[1:] + [(part, -half_wide) for part, half_wide in reversed(half[1:])]:
        grown = part + (part - 0.5) * 2 * wider / 58
        half_wide += math.copysign(wider, half_wide)
        corners.append((half_wide, back[0] + (front[0] - back[0]) * grown, back[1] + (front[1] - back[1]) * grown))
    return corners


def magazine():
    back, front = curve(BACK, 6), curve(FRONT, 6)
    steps = [0, 0.07, 0.15, 0.2, 0.225, 0.29, 0.36, 0.43, 0.5, 0.57, 0.64, 0.71, 0.78, 0.85, 0.905, 0.93, 0.965]
    loops = []
    for step in steps:
        ribs = min(max((step - 0.16) / 0.06, 0), 1) * min(max((0.93 - step) / 0.025, 0), 1)
        loops.append(magazine_loop(along(back, step), along(front, step), ribs))
    body = rings("magazine", loops)

    foot = rings("foot", [magazine_loop(along(back, step), along(front, step), 0, wider) for step, wider in ((0.957, 1.5), (0.99, 1.5), (1.0, 0.4))])
    lips = [plate("lip", [(386, -10), (386, -2.6), (427, -4.4), (431, -13)], 2, side * 8.6) for side in (1, -1)]
    catch = plate("magazine catch", [(384, -34), (380.5, -36), (380.5, -43), (388, -45), (388, -34)], 8)
    return [round_edges(body, 0.5, 1, 30), round_edges(foot, 0.5, 1), *[round_edges(lip, 0.5, 1) for lip in lips], round_edges(catch, 0.6, 1)]


CASE = [(0, 4.6), (0.4, 5.6), (1.4, 5.65), (2, 4.9), (3, 4.9), (4, 5.6), (30.5, 5.1), (32.6, 4.4), (33.4, 4.3), (38.6, 4.3)]


def case(at=0, above=0, right=0):
    """39 long, and hollow."""
    outer = [(at + ahead, radius) for ahead, radius in CASE]
    inner = [(at + 38.6, 3.9), (at + 30, 3.9), (at + 29, 2)]
    return round_edges(turned("case", outer + inner, 16, above, right), 0)


def bullet(at, above, right):
    profile = [(38, 3.9), (46, 3.7), (51, 2.7), (54.6, 1.4), (55.8, 0.5)]
    return round_edges(turned("bullet", [(at + ahead, radius) for ahead, radius in profile], 14, above, right), 0)


# How far ahead, above and to the right the two are that can be seen between the lips of a magazine.
ROUNDS = [(387, -5.4, 2.6), (388, -14.4, -2.6)]


def cases():
    return [case(*spot) for spot in ROUNDS]


def bullets():
    return [bullet(*spot) for spot in ROUNDS]


def empty():
    return [case(EMPTY_CASE[1] - 19.3)]


def marks():
    """How far one shoots with the slider there, in hundreds of metres."""
    made = []
    for number in range(1, 9):
        ahead, right = 478 + number * 3.1, 3.6 if number % 2 else -3.6
        made.append(written(str(number), 3.4, (right, ahead, 45.45 - (ahead - 460) * 0.0122), (0, 0, math.pi / 2)))
    return made


def stamps():
    """The number of this one, on its left."""
    return [written("٤٢٨٥١٧", 5, (-15.86, 455, -4.2), (math.pi / 2, 0, -math.pi / 2))]


def written(words, high, middle, turn):
    letters = bpy.data.curves.new("words", "FONT")
    letters.body, letters.size, letters.resolution_u = words, high * 0.001 * 1.4, 2
    letters.align_x, letters.align_y = "CENTER", "CENTER"
    thing = bpy.data.objects.new("words", letters)
    bpy.context.collection.objects.link(thing)
    thing.location, thing.rotation_euler = place(*middle), turn
    bpy.context.view_layer.update()

    mesh = bpy.data.meshes.new_from_object(thing.evaluated_get(bpy.context.evaluated_depsgraph_get()))
    mesh.transform(thing.matrix_world)
    bpy.data.objects.remove(thing)
    flat = bpy.data.objects.new("words", mesh)
    bpy.context.collection.objects.link(flat)
    return flat
