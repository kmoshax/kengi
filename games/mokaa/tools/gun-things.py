# The guns with round edges as plain triangles, for `importer guns`, which runs this:
#   blender -b -P games/mokaa/tools/gun-things.py -- <guns.json> <out.json>
import json
import os
import sys

import bpy

sys.path.append(os.path.dirname(__file__))
from gun_mesh import build

shapes, out = sys.argv[sys.argv.index("--") + 1:]


def triangles_of(name, gun, piece):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    materials = [bpy.data.materials.new(stuff) for stuff in ("steel", "wood")]
    thing = build(name, gun, materials, segments=1, pieces=(piece,))
    mesh = thing.evaluated_get(bpy.context.evaluated_depsgraph_get()).to_mesh()
    mesh.calc_loop_triangles()

    found = []
    for triangle in mesh.loop_triangles:
        if triangle.area < 1e-10:
            continue
        corners = [
            [round(part, 6) for part in (*mesh.vertices[vertex].co, *mesh.corner_normals[loop].vector)]
            for vertex, loop in zip(triangle.vertices, triangle.loops)
        ]
        found.append({"corners": corners, "isWood": triangle.material_index == 1})
    return found


def pieces_of(gun):
    return sorted({triangle["piece"] for triangle in gun["triangles"]})


with open(shapes) as file:
    guns = json.load(file)
with open(out, "w") as file:
    json.dump({name: {piece: triangles_of(name, gun, piece) for piece in pieces_of(gun)} for name, gun in guns.items()}, file)
