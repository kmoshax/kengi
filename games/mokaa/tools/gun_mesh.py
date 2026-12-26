# One gun out of the file that `importer guns` writes, as a mesh in Blender, for gun-pictures.py and gun-things.py. In metres, with the
# barrel along +x, up +z and its right side at -y.
import math

import bpy

# How long each one really is.
METRES = {"garand": 1.10, "thompson": 0.81, "bar": 1.21, "colt": 0.219, "kar98": 1.11, "mp40": 0.833, "mp44": 0.94, "p38": 0.216, "springfield": 1.1, "kar98sniper": 1.11,
          "shotgun": 1.0}


# What can be seen while nobody loads.
WHOLE = ("body", "bolt", "pump", "magazine")


# The first material is for steel, and the second one for wood.
def build(name, gun, materials, segments=3, pieces=WHOLE):
    triangles = [triangle for triangle in gun["triangles"] if triangle["piece"] in pieces]
    points = gun["points"]
    along = [points[corner][0] for triangle in gun["triangles"] if triangle["piece"] == "body" for corner in triangle["corners"]]
    size = METRES[name] / (max(along) - min(along))
    middle = (max(along) + min(along)) / 2

    # The original lies on its back: up is -z there, and right is +y.
    placed = [((x - middle) * size, -y * size, -z * size) for x, y, z in points]
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(placed, [], [triangle["corners"] for triangle in triangles])
    for material in materials:
        mesh.materials.append(material)
    for face, triangle in zip(mesh.polygons, triangles):
        face.material_index = 1 if triangle["isWood"] else 0
        face.use_smooth = True

    thing = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(thing)
    round_edges(thing, METRES[name], segments)
    return thing


# A real thing has no edge without a small round that catches light.
def round_edges(thing, length, segments):
    bpy.context.view_layer.objects.active = thing
    thing.select_set(True)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.mesh.remove_doubles(threshold=length * 0.0004)
    # The shortest edge of all decides how round the others may get.
    bpy.ops.mesh.dissolve_degenerate(threshold=length * 0.0015)
    bpy.ops.mesh.normals_make_consistent(inside=False)
    bpy.ops.object.mode_set(mode="OBJECT")

    bevel = thing.modifiers.new("round", "BEVEL")
    bevel.width = length * 0.0022
    bevel.segments = segments
    bevel.limit_method = "ANGLE"
    bevel.angle_limit = math.radians(38)
    bevel.harden_normals = True
