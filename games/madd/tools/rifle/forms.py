"""Solid forms out of numbers, in Blender. Places are in millimetres: to the right, ahead of the end of the stock, and above the middle of the barrel,
which are x, y and z in Blender."""
import math

import bmesh
import bpy
from mathutils import Vector

METRE = 0.001


def place(right, ahead, above):
    return Vector((right, ahead, above)) * METRE


def thing_of(name, shape):
    """A new thing from a mesh that is still being made."""
    bmesh.ops.recalc_face_normals(shape, faces=shape.faces)
    mesh = bpy.data.meshes.new(name)
    shape.to_mesh(mesh)
    shape.free()
    thing = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(thing)
    return thing


def rings(name, loops, closes=True):
    """A skin over loops of places that have the same number of places. With `closes` its two ends are closed."""
    shape = bmesh.new()
    rows = [[shape.verts.new(place(*corner)) for corner in loop] for loop in loops]
    for row, following in zip(rows, rows[1:]):
        for i in range(len(row)):
            beside = (i + 1) % len(row)
            shape.faces.new((row[i], row[beside], following[beside], following[i]))
    if closes:
        shape.faces.new(rows[0])
        shape.faces.new(rows[-1])
    return thing_of(name, shape)


def plate(name, outline, thick, middle=0):
    """An outline, given as ahead and above, that is so thick from left to right."""
    left, right = middle - thick / 2, middle + thick / 2
    return rings(name, [[(aside, *corner) for corner in outline] for aside in (left, right)])


def slab(name, outline, ahead):
    """An outline, given as right and above, that goes from one number to another along the barrel. Each of the two may depend on how high it is."""
    ends = [end if callable(end) else (lambda _, end=end: end) for end in ahead]
    return rings(name, [[(right, end(above), above) for right, above in outline] for end in ends])


def block(name, right, ahead, above):
    """From one number to another along each of the three ways."""
    corners = [(ahead[0], above[0]), (ahead[1], above[0]), (ahead[1], above[1]), (ahead[0], above[1])]
    return plate(name, corners, right[1] - right[0], (right[0] + right[1]) / 2)


def turned(name, profile, sides=24, above=0, right=0, closes=True):
    """As if made on a lathe that lies along the barrel. `profile` says how far ahead and how thick."""
    loops = []
    for ahead, radius in profile:
        angles = [2 * math.pi * side / sides for side in range(sides)]
        loops.append([(right + radius * math.cos(angle), ahead, above + radius * math.sin(angle)) for angle in angles])
    return rings(name, loops, closes)


def pin(name, middle, radius, right, sides=16, dome=0):
    """Something round that goes from left to right, such as a rivet. A dome rises in the middle of its outer end."""
    ahead, above = middle
    inner, outer = right
    steps = [(inner, 1), (outer, 1)]
    if dome:
        steps += [(outer + dome * 0.66, 0.74), (outer + dome, 0.28)]
    angles = [2 * math.pi * side / sides for side in range(sides)]
    return rings(name, [[(aside, ahead + radius * part * math.cos(angle), above + radius * part * math.sin(angle)) for angle in angles] for aside, part in steps])


def swept(name, path, section, upright=(0, 0, 1), closes=True):
    """A flat section, given as aside and outward, that is carried along a path. `section` may be a function of how much of the path is over, from 0 to 1."""
    points = [Vector(point) for point in path]
    loops = []
    for i, point in enumerate(points):
        along = (points[min(i + 1, len(points) - 1)] - points[max(i - 1, 0)]).normalized()
        aside = along.cross(Vector(upright)).normalized()
        outward = aside.cross(along)
        corners = section(i / (len(points) - 1)) if callable(section) else section
        loops.append([tuple(point + aside * x + outward * y) for x, y in corners])
    return rings(name, loops, closes)


def ring_of(radius, high=None, sides=12):
    return [(radius * math.cos(2 * math.pi * i / sides), (high or radius) * math.sin(2 * math.pi * i / sides)) for i in range(sides)]


def rounded(half_wide, low, high, power, sides):
    """A closed loop between a circle, with power 2, and a rectangle, with a large power."""
    middle, half_high = (low + high) / 2, (high - low) / 2
    corners = []
    for i in range(sides):
        angle = 2 * math.pi * i / sides
        x, y = math.cos(angle), math.sin(angle)
        far = (abs(x) ** power + abs(y) ** power) ** (-1 / power)
        corners.append((half_wide * x * far, middle + half_high * y * far))
    return corners


def across(low, high, half_wide, power, sides):
    """The same between two places that are given as ahead and above, for what is bent or leans."""
    corners = []
    for x, y in rounded(half_wide, 0, 1, power, sides):
        corners.append((x, low[0] + (high[0] - low[0]) * y, low[1] + (high[1] - low[1]) * y))
    return corners


def curve(points, steps=6):
    """Goes through all of these places without corners (Catmull and Rom, 1974)."""
    points = [Vector(point) for point in points]
    made = []
    for i in range(len(points) - 1):
        before, first, second, after = points[max(i - 1, 0)], points[i], points[i + 1], points[min(i + 2, len(points) - 1)]
        for step in range(steps):
            t = step / steps
            made.append(0.5 * (2 * first + (second - before) * t + (2 * before - 5 * first + 4 * second - after) * t * t
                               + (3 * first - before - 3 * second + after) * t * t * t))
    return [tuple(point) for point in made + [points[-1]]]


def between(table, at):
    """Reads a table of places and numbers, smoothly: each row begins with its place."""
    if at <= table[0][0]:
        return table[0][1:]
    for low, high in zip(table, table[1:]):
        if at <= high[0]:
            part = (at - low[0]) / (high[0] - low[0])
            part = part * part * (3 - 2 * part)
            return tuple(a + (b - a) * part for a, b in zip(low[1:], high[1:]))
    return table[-1][1:]


def hill(at, middle, half_wide, flat=0.4):
    """1 in the middle, 0 from `half_wide` on, and even in the part `flat` of it."""
    far = abs(at - middle) / half_wide
    part = min(max((1 - far) / (1 - flat), 0), 1)
    return part * part * (3 - 2 * part)


def without(thing, *tools):
    """Takes away whatever is inside of the tools."""
    for tool in tools:
        cut = thing.modifiers.new("cut", "BOOLEAN")
        cut.operation, cut.object, cut.solver = "DIFFERENCE", tool, "EXACT"
        settle(thing)
        bpy.data.objects.remove(tool)
    return thing


def settle(thing):
    """What all modifiers make of it becomes its mesh."""
    bpy.context.view_layer.update()
    made = bpy.data.meshes.new_from_object(thing.evaluated_get(bpy.context.evaluated_depsgraph_get()))
    thing.modifiers.clear()
    old, thing.data = thing.data, made
    bpy.data.meshes.remove(old)


def round_edges(thing, width, segments=2, angle=35):
    """A real thing has no edge without a small round that catches light."""
    shape = bmesh.new()
    shape.from_mesh(thing.data)
    bmesh.ops.remove_doubles(shape, verts=shape.verts, dist=0.00002)
    bmesh.ops.dissolve_limit(shape, angle_limit=math.radians(0.3), verts=shape.verts, edges=shape.edges)
    bmesh.ops.recalc_face_normals(shape, faces=shape.faces)
    shape.to_mesh(thing.data)
    shape.free()

    for face in thing.data.polygons:
        face.use_smooth = True
    if width:
        bevel = thing.modifiers.new("round", "BEVEL")
        bevel.width, bevel.segments = width * METRE, segments
        bevel.limit_method, bevel.angle_limit = "ANGLE", math.radians(angle)
        bevel.harden_normals = True
        bevel.use_clamp_overlap = True
        settle(thing)
    thing.data.set_sharp_from_angle(angle=math.radians(50))

    # Large faces stay flat right up to their edges, and only the small rounds between them turn.
    flat = thing.modifiers.new("flat", "WEIGHTED_NORMAL")
    flat.mode, flat.weight, flat.keep_sharp = "FACE_AREA", 50, True
    settle(thing)
    return thing


def joined(name, things):
    """One thing of several, which keeps their materials."""
    bpy.ops.object.select_all(action="DESELECT")
    for thing in things:
        thing.select_set(True)
    bpy.context.view_layer.objects.active = things[0]
    if len(things) > 1:
        bpy.ops.object.join()
    things[0].name = things[0].data.name = name
    return things[0]


def along(points, part):
    """The place where this part of a path is over."""
    points = [Vector(point) for point in points]
    lengths = [(b - a).length for a, b in zip(points, points[1:])]
    left = part * sum(lengths)
    for a, b, length in zip(points, points[1:], lengths):
        if left <= length:
            return tuple(a.lerp(b, left / length))
        left -= length
    return tuple(points[-1])
