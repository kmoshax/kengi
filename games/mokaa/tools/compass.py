# Draws the instrument at the lower edge of the picture: python3 games/mokaa/tools/compass.py <folder of pictures> <numerals.kf>
#
# Nothing here has light in it. Each thing is worked out as a height and a stuff, and gives two pictures: its colour, and its relief, which the
# engine lights with whatever reaches the place where the player stands.
import math
import sys

import numpy as np
from PIL import Image

out, numerals = sys.argv[1:3]
chance = np.random.default_rng(1944)

ENAMEL = (0.0050, 0.0047, 0.0042)
BRASS = (0.62, 0.40, 0.14)
STEEL = (0.17, 0.165, 0.16)
PAINT = (0.80, 0.75, 0.62)
RADIUM = (0.80, 0.84, 0.55)
RED = (0.62, 0.075, 0.035)

PAINTED, METAL, SHINING = 0.5, 0.0, 1.0


def smooth(low, high, value):
    part = np.clip((value - low) / (high - low), 0, 1)
    return part * part * (3 - 2 * part)


# Noise that joins at its left and right end, from 0 to 1. `size` is how many pixels a spot is wide and high.
def noise(shape, size, octaves=4):
    total, weight = np.zeros(shape), 0
    for octave in range(octaves):
        columns = max(1, round(shape[1] / size[0] * 2**octave))
        rows = max(1, round(shape[0] / size[1] * 2**octave))
        grid = chance.random((rows + 2, columns))
        x = np.arange(shape[1]) / shape[1] * columns
        y = np.arange(shape[0]) / shape[0] * rows
        left, low = x.astype(int), y.astype(int)
        across, down = smooth(0, 1, x - left), smooth(0, 1, y - low)[:, None]
        right = (left + 1) % columns
        upper = grid[low][:, left] * (1 - across) + grid[low][:, right] * across
        lower = grid[low + 1][:, left] * (1 - across) + grid[low + 1][:, right] * across
        total += (upper * (1 - down) + lower * down) * 0.5**octave
        weight += 0.5**octave
    return total / weight


# Thin scratches that run along the thing, from 0 to 1.
def scratches(shape, count):
    marks = np.zeros(shape)
    for _ in range(count):
        length = int(chance.uniform(10, shape[1] * 0.03) + 4)
        x, y = chance.integers(shape[1]), chance.uniform(0, shape[0])
        slope = chance.normal(0, 0.12)
        steps = np.arange(length)
        rows = np.clip(y + steps * slope, 0, shape[0] - 1).astype(int)
        fade = np.sin(steps / length * math.pi)
        columns = (x + steps) % shape[1]
        marks[rows, columns] = np.maximum(marks[rows, columns], fade * chance.uniform(0.3, 1))
    return marks


# The letters of an engraving machine: one stroke of the same width everywhere, with round ends. 1 high, and each a list of lines.
def round_line(middle, radius, begin, end, steps=14):
    angles = np.radians(np.linspace(begin, end, steps))
    return [(middle[0] + radius[0] * math.cos(a), middle[1] + radius[1] * math.sin(a)) for a in angles]


LETTERS = {
    "N": (0.62, [[(0, 0), (0, 1), (0.62, 0), (0.62, 1)]]),
    "E": (0.50, [[(0.50, 1), (0, 1), (0, 0), (0.50, 0)], [(0, 0.52), (0.42, 0.52)]]),
    "S": (0.56, [round_line((0.28, 0.745), (0.27, 0.255), 25, 270) + round_line((0.28, 0.25), (0.28, 0.25), 90, -155)]),
    "W": (0.92, [[(0, 1), (0.22, 0), (0.46, 0.86), (0.70, 0), (0.92, 1)]]),
    "0": (0.54, [round_line((0.27, 0.5), (0.27, 0.5), 0, 360, 32)]),
    "1": (0.20, [[(0, 0.78), (0.20, 1), (0.20, 0)]]),
    "2": (0.52, [round_line((0.26, 0.73), (0.26, 0.27), 165, -38) + [(0, 0), (0.54, 0)]]),
    "3": (0.52, [round_line((0.25, 0.745), (0.24, 0.255), 150, -90) + round_line((0.25, 0.245), (0.27, 0.245), 90, -150)]),
    "4": (0.58, [[(0.44, 0), (0.44, 1), (0, 0.30), (0.58, 0.30)]]),
    "5": (0.52, [[(0.48, 1), (0.07, 1), (0.03, 0.55)] + round_line((0.25, 0.32), (0.27, 0.32), 125, -145)]),
    "6": (0.54, [[(0.44, 1), (0.06, 0.48)] + round_line((0.27, 0.29), (0.27, 0.29), 150, 510, 28)]),
    "7": (0.50, [[(0, 1), (0.50, 1), (0.15, 0)]]),
    "8": (0.54, [round_line((0.27, 0.76), (0.23, 0.24), -90, 270, 26), round_line((0.27, 0.26), (0.27, 0.26), 90, 450, 26)]),
    "9": (0.54, [round_line((0.27, 0.71), (0.27, 0.29), -30, 330, 28) + [(0.48, 0.52), (0.10, 0)]]),
}


# How far every pixel is from a line, for pixels near it only.
def draw_line(field, begin, end, reach):
    height, width = field.shape
    low_x, high_x = int(min(begin[0], end[0]) - reach), int(max(begin[0], end[0]) + reach) + 1
    low_y, high_y = max(0, int(min(begin[1], end[1]) - reach)), min(height, int(max(begin[1], end[1]) + reach) + 1)
    if low_y >= high_y:
        return
    columns, rows = np.arange(low_x, high_x), np.arange(low_y, high_y)
    x, y = np.meshgrid(columns + 0.5, rows + 0.5)
    way = (end[0] - begin[0], end[1] - begin[1])
    square = max(way[0] ** 2 + way[1] ** 2, 1e-9)
    part = np.clip(((x - begin[0]) * way[0] + (y - begin[1]) * way[1]) / square, 0, 1)
    far = np.hypot(x - begin[0] - part * way[0], y - begin[1] - part * way[1])
    place = np.ix_(rows, columns % width)
    field[place] = np.minimum(field[place], far)


def write(field, words, middle, low, size, reach, apart=0.26):
    wide = sum(LETTERS[letter][0] for letter in words) + apart * (len(words) - 1)
    x = middle - wide * size / 2
    for letter in words:
        for line in LETTERS[letter][1]:
            for begin, end in zip(line, line[1:]):
                draw_line(field, (x + begin[0] * size, low + begin[1] * size), (x + end[0] * size, low + end[1] * size), reach)
        x += (LETTERS[letter][0] + apart) * size


# Lays stuff over stuff. The first row of every field is the lowest one.
class Sheet:
    def __init__(self, shape):
        self.height = np.zeros(shape)
        self.color = np.zeros((*shape, 3))
        self.rough = np.full(shape, 0.5)
        self.kind = np.full(shape, PAINTED)
        self.cover = np.ones(shape)

    def lay(self, where, color, rough, kind):
        shade = np.asarray(color) if np.ndim(color) == 3 else np.broadcast_to(color, self.color.shape)
        self.color += (shade - self.color) * where[..., None]
        self.rough += (rough - self.rough) * where
        self.kind += (kind - self.kind) * where

    # `lean` is how much the whole thing looks up, as something that lies before us does.
    def save(self, name, lean=0.0, wraps=True):
        height = np.pad(self.height, ((1, 1), (1, 1)), mode="edge")
        if wraps:
            height[:, 0], height[:, -1] = height[:, -2], height[:, 1]
        right = (height[1:-1, 2:] - height[1:-1, :-2]) / 2
        above = (height[2:, 1:-1] - height[:-2, 1:-1]) / 2
        normal = np.stack([-right, lean - above, np.ones_like(right)], axis=-1)
        normal /= np.linalg.norm(normal, axis=-1, keepdims=True)

        light = np.clip(self.color, 0, 1)
        shown = np.where(light <= 0.0031308, light * 12.92, 1.055 * np.maximum(light, 1e-9) ** (1 / 2.4) - 0.055)
        keep(f"{out}/{name}.png", np.dstack([shown, self.cover]))
        keep(f"{out}/{name}-relief.png", np.dstack([normal[..., :2] * 0.5 + 0.5, self.rough, self.kind]))


def keep(path, numbers):
    rows = np.round(np.clip(numbers[::-1], 0, 1) * 255).astype(np.uint8)
    Image.fromarray(rows, "RGBA").save(path, optimize=True)


# Black enamel, rubbed off where hands touch it, so that brass comes through.
def enamel(sheet, worn, dust):
    shape = sheet.height.shape
    sheet.lay(np.ones(shape), ENAMEL, 0.74 + 0.22 * noise(shape, (40, 20)), PAINTED)
    grey = noise(shape, (180, 60))[..., None]
    sheet.color += (np.asarray((0.013, 0.012, 0.0095)) - sheet.color) * (dust * smooth(0.45, 0.8, grey))
    sheet.lay(worn, np.asarray(BRASS) * (0.75 + 0.4 * noise(shape, (30, 12)))[..., None], 0.30, METAL)
    fine = scratches(shape, shape[0] * shape[1] // 5200)
    sheet.lay(fine * 0.35, (0.16, 0.15, 0.13), 0.4, PAINTED)
    sheet.height += (noise(shape, (9, 9), 3) - 0.5) * 0.5 - fine * 0.25


# Paint in an engraved line. It has come out in places.
def fill(sheet, field, wide, color, kind, depth, lost=0.24):
    shape = sheet.height.shape
    inside = smooth(wide + 0.7, wide - 0.7, field)
    sheet.height -= depth * smooth(wide * 1.25, wide * 0.55, field)
    left = smooth(lost, lost + 0.09, noise(shape, (14, 10), 4))
    aged = np.asarray(color) * (0.72 + 0.42 * noise(shape, (22, 16)))[..., None]
    sheet.lay(inside, np.asarray(ENAMEL) * 0.6, 0.8, PAINTED)
    sheet.lay(inside * left, aged, 0.72, kind)


# Once around from north to north, between two heights. Numbers are tens of degrees, as on such instruments.
def engrave(sheet, low, top, room, letters):
    tall, wide = sheet.height.shape
    radium, paint = np.full((tall, wide), 1e3), np.full((tall, wide), 1e3)
    degree, reach = wide / 360, room * 0.12
    for degrees in range(0, 360, 5):
        is_main, is_named, is_ten = degrees % 90 == 0, degrees % 30 == 0, degrees % 10 == 0
        length = 0.30 if is_named else 0.21 if is_ten else 0.12
        for turn in (0, 360):
            x = (degrees + turn) * degree
            draw_line(radium if is_main else paint, (x, top), (x, top - room * length), reach)
    for degrees in range(0, 360, 30):
        words = {0: "N", 90: "E", 180: "S", 270: "W"}.get(degrees, str(degrees // 10))
        is_main = degrees % 90 == 0
        write(radium if is_main else paint, words, degrees * degree, low, room * letters * (1.18 if is_main else 1), reach)

    fill(sheet, paint, room * 0.022, PAINT, PAINTED, 1.8)
    fill(sheet, radium, room * 0.034, RADIUM, 0.80, 2.2, lost=0.18)


# The face that turns.
def card(name, tall, wide, letters):
    sheet = Sheet((tall, wide))
    rows = (np.arange(tall)[:, None] + 0.5) / tall
    edge = smooth(0.94, 1.0, rows) + smooth(0.06, 0.0, rows)
    worn = np.clip(edge * smooth(0.35, 0.65, noise((tall, wide), (60, 9))), 0, 1)
    enamel(sheet, np.broadcast_to(worn, (tall, wide)), 0.55)

    engrave(sheet, tall * 0.10, tall * 0.93, tall, letters)
    sheet.save(name, lean=0.35)


# The case around it: a bar of brass under black enamel. It has a window in the middle, a line for life on its left and a trough on its right.
def case(name, tall, wide, window, life, trough):
    sheet = Sheet((tall, wide))
    x = (np.arange(wide) + 0.5) / wide * 2 - 1
    x, y = np.meshgrid(x, (np.arange(tall) + 0.5) / tall * 2 - 1)
    per = wide / tall

    # How far inside of a box with round corners a place is, in heights.
    def inside(begin, end, high, corner):
        middle, half = (begin + end) / 2, (end - begin) / 2
        past = np.stack([np.abs(x - middle) * per - half * per + corner, np.abs(y) - high + corner])
        return corner - np.hypot(*np.maximum(past, 0)) - np.minimum(np.max(past, axis=0), 0)

    # It gets thinner toward its ends.
    thin = 0.95 - 0.30 * smooth(0.55, 1.0, np.abs(x))
    whole = np.minimum(thin - np.abs(y), (1 - np.abs(x)) * per)
    opening = inside(-window, window, 0.70, 0.22)
    dug = inside(*trough, 0.56, 0.2)
    rounded = np.sqrt(np.clip(1 - (1 - np.clip(whole / 0.12, 0, 1)) ** 2, 0, 1))
    lip = smooth(0.0, 0.07, -opening)
    bed = smooth(-0.02, 0.16, dug)

    sheet.height += tall * (0.10 * rounded + 0.05 * lip - 0.10 * bed)
    edges = smooth(0.10, 0.045, whole) + smooth(0.085, 0.035, -opening) * (opening < 0.02) + smooth(0.05, 0.015, np.abs(dug))
    rubbed = np.clip(edges, 0, 1) * smooth(0.40, 0.66, noise((tall, wide), (120, 70), 5))
    enamel(sheet, np.clip(rubbed, 0, 1), 0.5)
    sheet.lay(bed, np.asarray((0.013, 0.0125, 0.012)), 0.75, PAINTED)

    groove = np.full((tall, wide), 1e3)
    place = lambda part: (part + 1) / 2 * wide
    marks = np.full((tall, wide), 1e3)
    for i in range(11):
        at = place(life[0] + (life[1] - life[0]) * i / 10)
        draw_line(marks, (at, tall * 0.70), (at, tall * (0.80 if i % 5 == 0 else 0.76)), tall * 0.1)
    fill(sheet, marks, tall * 0.011, PAINT, PAINTED, 1.4)
    draw_line(groove, (place(life[0]), tall * 0.5), (place(life[1]), tall * 0.5), tall * 0.2)
    sheet.height -= tall * 0.045 * smooth(tall * 0.105, tall * 0.075, groove)
    sheet.lay(smooth(tall * 0.092, tall * 0.082, groove), (0.010, 0.0095, 0.009), 0.8, PAINTED)

    # What stands higher throws shade on what turns behind the window.
    shade = 0.85 * smooth(0.22, 0.0, opening + 0.12 * smooth(0.2, -0.5, y))
    pane = smooth(-0.012, 0.012, opening)
    # What turns goes deeper and deeper behind both ends.
    shade = np.maximum(shade, 0.8 * smooth(0.86, 1.0, np.abs(x) / window))
    sheet.lay(pane, (0.0, 0.0, 0.0), 1.0, PAINTED)
    sheet.cover = smooth(0, 2.2 / tall, whole) * (1 - pane * (1 - shade))

    # A wire across the window says which way is ahead.
    wire = np.abs(x) * per * tall / 2
    lies = smooth(tall * 0.018, tall * 0.010, wire) * pane
    sheet.lay(lies, BRASS, 0.3, METAL)
    sheet.height += tall * 0.03 * smooth(tall * 0.02, 0, wire) * pane
    sheet.cover = np.maximum(sheet.cover, lies)
    sheet.save(name, lean=0.35, wraps=False)


# The rim of a compass that lies open: a milled edge to turn it by, a groove, the face, and a lip of brass.
def rim(name, tall, wide):
    sheet = Sheet((tall, wide))
    y = np.broadcast_to((np.arange(tall)[:, None] + 0.5) / tall, (tall, wide))
    x = np.broadcast_to(np.arange(wide) + 0.5, (tall, wide))
    face = smooth(0.06, 0.09, y) * smooth(0.79, 0.76, y)
    milled = smooth(0.80, 0.83, y)
    lip = smooth(0.09, 0.06, y)

    worn = smooth(0.70, 0.78, y) * smooth(0.42, 0.64, noise((tall, wide), (90, 60)))
    enamel(sheet, worn, 0.55)
    teeth = 0.5 + 0.5 * np.cos(x / wide * 2 * math.pi * 300)
    sheet.height += tall * (0.05 * milled * teeth + 0.05 * lip - 0.05 * smooth(0.035, 0.0, np.abs(y - 0.79)))
    sheet.height += tall * 0.10 * milled * np.sqrt(np.clip(1 - ((y - 0.83) / 0.19) ** 2, 0, 1))
    bright = noise((tall, wide), (70, 30))
    sheet.lay(milled, np.asarray(BRASS) * (0.35 + 0.65 * teeth * smooth(0.25, 0.7, bright))[..., None], 0.34, METAL)
    sheet.lay(lip, np.asarray(BRASS) * (0.6 + 0.5 * bright)[..., None], 0.3, METAL)

    engrave(sheet, tall * 0.13, tall * 0.735, tall * 0.61, 0.46)
    sheet.cover = smooth(1.0, 0.975, y + 0.022 * (1 - teeth)) * smooth(0.0, 0.02, y)
    sheet.save(name, lean=0.4)


# A round bar under enamel, with a groove where something lies.
def rail(name, tall, wide):
    sheet = Sheet((tall, wide))
    y = np.broadcast_to((np.arange(tall)[:, None] + 0.5) / tall * 2 - 1, (tall, wide))
    worn = smooth(0.35, 0.7, np.abs(y)) * (0.35 + 0.65 * smooth(0.35, 0.65, noise((tall, wide), (24, 30))))
    enamel(sheet, worn, 0.4)
    sheet.height += tall * 0.35 * np.sqrt(np.clip(1 - y * y, 0, 1)) - tall * 0.14 * smooth(0.45, 0.30, np.abs(y))
    sheet.lay(smooth(0.42, 0.34, np.abs(y)), (0.010, 0.0095, 0.009), 0.8, PAINTED)
    sheet.cover = smooth(1.0, 0.86, np.abs(y))
    sheet.save(name, lean=0.3)


# The paint that shows life. It lies in the groove of the case.
def filling(name, tall, wide, color, kind):
    sheet = Sheet((tall, wide))
    y = (np.arange(tall)[:, None] + 0.5) / tall * 2 - 1
    sheet.height += tall * 0.22 * np.sqrt(np.clip(1 - y * y, 0, 1))
    sheet.height += noise((tall, wide), (30, 12)) * 1.2
    aged = np.asarray(color) * (0.78 + 0.35 * noise((tall, wide), (60, 20)))[..., None]
    sheet.lay(np.ones((tall, wide)), aged, 0.6, kind)
    sheet.save(name, lean=0.35)


# A cartridge from the side, turned on a lathe. All lengths are millimetres: the case, and then the bullet.
def cartridge(name, rim, base, neck, shoulder, length, bullet, whole, tip, high=256):
    scale = high / (whole * 1.02)
    wide = round(rim * 1.08 * scale)
    y = (np.arange(high)[:, None] + 0.5) / scale
    x = ((np.arange(wide) + 0.5)[None, :] - wide / 2) / scale

    begin, end = shoulder
    body = np.interp(y, [0, 0.4, 1.2, 1.3, 2.4, 3.4, begin, end, length], [rim * 0.94, rim, rim, base * 0.86, base * 0.86, base, base * 0.955, neck, neck])
    part = np.clip((y - length) / (whole - length), 0, 1)
    nose = bullet * np.where(part < 0.25, 1, np.sqrt(np.clip(1 - np.clip((part - 0.25) / 0.75, 0, 1) ** tip, 0, 1)))
    radius = np.where(y <= length, body, nose) / 2
    slope = np.gradient(radius[:, 0], 1 / scale)[:, None]

    around = np.clip(x / np.maximum(radius, 1e-3), -1, 1)
    normal = np.stack(np.broadcast_arrays(around, -np.clip(slope, -1.5, 1.5) + 0.12, np.sqrt(1 - around**2) + 0.02), axis=-1)
    normal /= np.linalg.norm(normal, axis=-1, keepdims=True)

    shape = (high, wide)
    stained = noise(shape, (26, 40))[..., None]
    copper, metal = np.asarray((0.55, 0.25, 0.12)), np.asarray((0.66, 0.42, 0.13))
    color = np.where(y[..., None] <= length, metal, copper) * (0.72 + 0.45 * stained)
    color = color * (1 - 0.45 * np.exp(-(((y - length) / 0.5) ** 2)))[..., None]
    light = np.clip(color, 0, 1)
    shown = 1.055 * light ** (1 / 2.4) - 0.055
    cover = np.clip((radius - np.abs(x)) * scale + 0.5, 0, 1) * (y < whole)
    rough = 0.24 + 0.2 * noise(shape, (18, 24))
    keep(f"{out}/{name}.png", np.dstack([shown, cover]))
    keep(f"{out}/{name}-relief.png", np.dstack([normal[..., :2] * 0.5 + 0.5, rough, np.zeros(shape)]))


# A grenade from the side, turned on a lathe and `whole` millimetres high, with a flat piece of steel along its right side if it has one.
# `radius` and `color` say how it is at each height, and `cut` how deep it is cut at every place.
def grenade(name, whole, wide, radius, color, cut=None, lever=None, high=256):
    scale = high / (whole * 1.02)
    shape = (high, round(wide * scale))
    y = (np.arange(high)[:, None] + 0.5) / scale
    x = ((np.arange(shape[1]) + 0.5)[None, :] - shape[1] / 2) / scale
    half = radius(y)
    around = np.clip(x / np.maximum(half, 1e-3), -1, 1)
    height = np.broadcast_to(np.sqrt(1 - around**2) * half, shape)
    height = height - (cut(np.arcsin(around), y) if cut else 0)
    cover = np.clip((half - np.abs(x)) * scale + 0.5, 0, 1) * (y < whole) * np.ones(shape)
    dark = 0.35 * smooth(0.0, 1.2, cut(np.arcsin(around), y)) if cut else 0
    shade = color(y) * ((0.7 + 0.5 * noise(shape, (26, 30))) * (1 - dark))[..., None]

    if lever:
        far = lever(x, y)
        steel = np.clip(far * scale + 0.5, 0, 1)
        height = np.where(far > 0, half + 2 * np.sqrt(np.clip(far, 0, 1)), height)
        shade += (np.asarray((0.42, 0.40, 0.36)) - shade) * steel[..., None]
        cover = np.maximum(cover, steel)

    rise, right = np.gradient(height, 1 / scale)
    normal = np.stack([-np.clip(right, -3, 3), 0.15 - np.clip(rise, -1.5, 1.5), np.ones(shape)], axis=-1)
    normal /= np.linalg.norm(normal, axis=-1, keepdims=True)
    shown = 1.055 * np.clip(shade, 0.0031, 1) ** (1 / 2.4) - 0.055
    keep(f"{out}/{name}.png", np.dstack([shown, cover]))
    keep(f"{out}/{name}-relief.png", np.dstack([normal[..., :2] * 0.5 + 0.5, 0.42 + 0.2 * noise(shape, (18, 24)), np.full(shape, 0.3)]))


# Iron cut into squares, and a lever that ends beside it.
def pineapple(name):
    def radius(y):
        body = 29 * np.clip(1 - np.abs(np.clip(y / 76, 0, 1) * 2 - 1) ** 2.6, 0, 1) ** 0.5
        return np.where(y < 74, body, np.where(y < 86, 11.5, np.where(y < 98, 9, 0)))

    def cut(angle, y):
        rows = np.abs((y - 9) / 58 * 5 % 1 - 0.5)
        columns = np.abs(angle / (math.pi / 4) % 1 - 0.5)
        inside = smooth(5, 9, y) * smooth(71, 67, y)
        return 3.2 * np.maximum(smooth(0.36, 0.46, rows), smooth(0.36, 0.46, columns)) * inside

    def lever(x, y):
        head = np.minimum(np.minimum(x + 4, 24 - x), np.minimum(y - 92, 97 - y))
        middle = 21.5 + 11 * smooth(92, 68, y)
        return np.maximum(head, np.minimum(2.6 - np.abs(x - middle), np.minimum(y - 14, 97 - y)))

    olive = np.asarray((0.20, 0.21, 0.10))
    grenade(name, 98, 74, radius, lambda y: np.broadcast_to(olive, (*y.shape, 3)), cut, lever)


# A can of steel on a handle of wood.
def stick(name):
    places = [0, 2, 20, 21, 90, 150, 220, 226, 236, 237, 243, 244, 306, 307, 312, 315]
    sizes = [12, 14.8, 14.8, 14.2, 12.4, 11.5, 12.5, 13, 18, 31, 33, 31.5, 31.5, 33, 33, 30]
    grey, wood, steel = np.asarray((0.16, 0.18, 0.15)), np.asarray((0.46, 0.28, 0.13)), np.asarray((0.34, 0.33, 0.30))
    color = lambda y: np.where(y[..., None] > 222, grey, np.where(y[..., None] > 20, wood, steel))
    grenade(name, 315, 70, lambda y: np.interp(y, places, sizes), color)


# The edge of one stroke as rounds of points. A closed stroke has two, and the inner one goes the other way.
def edge_of(line, half):
    line = [np.asarray(point) for i, point in enumerate(line) if i == 0 or math.dist(point, line[i - 1]) > 1e-6]
    is_closed = np.hypot(*(line[0] - line[-1])) < 1e-6
    if is_closed:
        line = line[:-1]

    def beside(i, side):
        before = line[i - 1] if i > 0 or is_closed else None
        after = line[(i + 1) % len(line)] if i < len(line) - 1 or is_closed else None
        ways = [way for way in (None if before is None else line[i] - before, None if after is None else after - line[i]) if way is not None]
        ways = [way / np.hypot(*way) for way in ways]
        outs = [np.asarray((-way[1], way[0])) for way in ways]
        out = sum(outs) / len(outs)
        return line[i] + out / max(np.dot(out, out), 0.2) * half * side

    count = range(len(line))
    left, right = [beside(i, 1) for i in count], [beside(i, -1) for i in count]
    if is_closed:
        return [left, right[::-1]]

    def cap(middle, begin):
        angle = math.atan2(*(begin - middle)[::-1])
        return [middle + half * np.asarray((math.cos(angle - a), math.sin(angle - a))) for a in np.linspace(0, math.pi, 7)[1:-1]]

    return [left + cap(line[-1], left[-1]) + right[::-1] + cap(line[0], right[0])]


# The same numerals for numbers that change, as outlines for the game.
def write_numerals(path, half=0.066):
    rows = []
    for figure in "0123456789":
        wide, lines = LETTERS[figure]
        strokes = []
        for line in lines:
            for points in edge_of(line, half):
                strokes += [f".{'line' if i else 'move'}(({x + (0.54 - wide) / 2:.3f}, {y:.3f}))" for i, (x, y) in enumerate(points)]
        rows.append(f"    Outline([{', '.join(strokes)}]),")
    text = "import screen.*\n\n// Made by tools/compass.py.\n/// From 0 to 9 as an engraving machine cuts them, 1 high and 0.54 wide.\nconst numerals = [\n"
    open(path, "w").write(text + "\n".join(rows) + "\n]\n")


card("card", 128, 6144, 0.42)
case("case", 192, 3456, 0.50, (-0.86, -0.555), (0.545, 0.865))
filling("life", 24, 768, PAINT, 0.74)
filling("wound", 24, 768, RED, PAINTED)
cartridge("rifle-round", 12.0, 11.9, 8.6, (49.5, 53.5), 63.3, 7.8, 84.8, 1.7)
cartridge("pistol-round", 9.96, 9.9, 9.65, (12, 14), 19.15, 9.0, 29.7, 2.0)
rim("rim", 160, 6144)
rail("rail", 32, 1024)
pineapple("pineapple")
stick("stick-grenade")
write_numerals(numerals)
