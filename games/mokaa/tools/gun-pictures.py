# Renders each gun from its right side, with a clear background, in soft light from above:
#   blender -b -P games/mokaa/tools/gun-pictures.py -- <guns.json> <materials folder> <out folder> [<gun>...]
# guns.json comes from gun-shapes.ts.
import json
import math
import sys

import bpy

given = sys.argv[sys.argv.index("--") + 1:]
shapes, materials, out = given[:3]
guns = json.load(open(shapes))
wanted = given[3:] or list(guns)

# How long each one really is.
METRES = {"garand": 1.10, "thompson": 0.81, "bar": 1.21, "colt": 0.219, "kar98": 1.11, "mp40": 0.833, "mp44": 0.94, "p38": 0.216}

WIDE = 1600
# Free room around the gun, as a part of its length, so that nothing touches the edge.
AIR = 0.05


def clear():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.samples = 48
    scene.cycles.use_denoising = True
    scene.render.film_transparent = True
    scene.render.image_settings.file_format = "PNG"
    scene.render.image_settings.color_mode = "RGBA"
    scene.view_settings.view_transform = "AgX"
    scene.view_settings.look = "AgX - Medium High Contrast"
    return scene


def build(name):
    gun = guns[name]
    points = gun["points"]
    along = [point[0] for point in points]
    size = METRES[name] / (max(along) - min(along))
    middle = (max(along) + min(along)) / 2

    # The original lies on its back: its grip points up.
    placed = [((x - middle) * size, y * size, -z * size) for x, y, z in points]
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(placed, [], [triangle["corners"] for triangle in gun["triangles"]])
    mesh.materials.append(steel(METRES[name]))
    mesh.materials.append(wood(METRES[name]))
    for face, triangle in zip(mesh.polygons, gun["triangles"]):
        face.material_index = 1 if triangle["isWood"] else 0
        face.use_smooth = True

    thing = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(thing)
    round_edges(thing, METRES[name])
    return thing


# A real thing has no edge without a small round that catches light.
def round_edges(thing, length):
    bpy.context.view_layer.objects.active = thing
    thing.select_set(True)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.mesh.remove_doubles(threshold=length * 0.0004)
    bpy.ops.mesh.normals_make_consistent(inside=False)
    bpy.ops.object.mode_set(mode="OBJECT")

    bevel = thing.modifiers.new("round", "BEVEL")
    bevel.width = length * 0.0022
    bevel.segments = 3
    bevel.limit_method = "ANGLE"
    bevel.angle_limit = math.radians(38)
    bevel.harden_normals = True


def nodes_of(name):
    material = bpy.data.materials.new(name)
    material.use_nodes = True
    return material, material.node_tree.nodes, material.node_tree.links


def picture(nodes, links, path, scale, is_color, turned=False):
    place = nodes.new("ShaderNodeTexCoord")
    mapping = nodes.new("ShaderNodeMapping")
    mapping.inputs["Scale"].default_value = (scale, scale, scale)
    if turned:
        mapping.inputs["Rotation"].default_value = (0, math.radians(90), 0)
    image = nodes.new("ShaderNodeTexImage")
    image.image = bpy.data.images.load(path)
    image.projection = "BOX"
    image.projection_blend = 0.3
    if not is_color:
        image.image.colorspace_settings.name = "Non-Color"
    links.new(place.outputs["Object"], mapping.inputs["Vector"])
    links.new(mapping.outputs["Vector"], image.inputs["Vector"])
    return image


def bumped(nodes, links, image, surface, strength, distance):
    bump = nodes.new("ShaderNodeBump")
    bump.inputs["Strength"].default_value = strength
    bump.inputs["Distance"].default_value = distance
    links.new(image.outputs["Color"], bump.inputs["Height"])
    links.new(bump.outputs["Normal"], surface.inputs["Normal"])


# Walnut, rubbed with oil: dark, reddish, a little shiny.
def wood(length):
    material, nodes, links = nodes_of("wood")
    surface = nodes["Principled BSDF"]
    folder = f"{materials}/wood_table_001"
    color = picture(nodes, links, f"{folder}/color.jpg", 1.6, True, turned=True)
    dyed = nodes.new("ShaderNodeMix")
    dyed.data_type = "RGBA"
    dyed.blend_type = "MULTIPLY"
    dyed.inputs["Factor"].default_value = 1
    dyed.inputs["B"].default_value = (0.95, 0.68, 0.40, 1)
    links.new(color.outputs["Color"], dyed.inputs["A"])
    links.new(dyed.outputs["Result"], surface.inputs["Base Color"])
    surface.inputs["Roughness"].default_value = 0.42
    surface.inputs["Coat Weight"].default_value = 0.15
    bumped(nodes, links, picture(nodes, links, f"{folder}/height.jpg", 1.6, False, turned=True), surface, 0.25, length * 0.001)
    return material


# Blued steel, worn a little unevenly.
def steel(length):
    material, nodes, links = nodes_of("steel")
    surface = nodes["Principled BSDF"]
    surface.inputs["Base Color"].default_value = (0.05, 0.053, 0.062, 1)
    surface.inputs["Metallic"].default_value = 0.85
    worn = picture(nodes, links, f"{materials}/rusty_metal_02/rough.jpg", 2.4, False)
    between = nodes.new("ShaderNodeMapRange")
    between.inputs["To Min"].default_value = 0.2
    between.inputs["To Max"].default_value = 0.42
    links.new(worn.outputs["Color"], between.inputs["Value"])
    links.new(between.outputs["Result"], surface.inputs["Roughness"])
    return material


def light(name, place, turn, size, power, length):
    lamp = bpy.data.lights.new(name, "AREA")
    lamp.shape = "RECTANGLE"
    lamp.size, lamp.size_y = size[0] * length, size[1] * length
    lamp.energy = power * length * length
    thing = bpy.data.objects.new(name, lamp)
    thing.location = [part * length for part in place]
    thing.rotation_euler = [math.radians(part) for part in turn]
    bpy.context.collection.objects.link(thing)


def photograph(scene, thing, name):
    length = METRES[name]
    corners = [thing.matrix_world @ vertex.co for vertex in thing.data.vertices]
    low, high = min(corner.z for corner in corners), max(corner.z for corner in corners)

    camera = bpy.data.objects.new("camera", bpy.data.cameras.new("camera"))
    camera.data.type = "ORTHO"
    camera.data.ortho_scale = length * (1 + 2 * AIR)
    camera.location = (0, -3 * length, (low + high) / 2)
    camera.rotation_euler = (math.radians(90), 0, 0)
    bpy.context.collection.objects.link(camera)
    scene.camera = camera

    light("above", (0, -0.55, 0.95), (30, 0, 0), (1.6, 0.35), 40, length)
    light("before", (0, -1.4, 0.05), (88, 0, 0), (2.2, 0.8), 9, length)
    light("below", (0, -0.9, -0.8), (131, 0, 0), (2, 0.5), 5, length)
    light("edge", (0, 0.7, 0.8), (-42, 0, 0), (1.6, 0.2), 16, length)

    scene.render.resolution_x = WIDE
    scene.render.resolution_y = round(WIDE * (high - low + 2 * AIR * length) / camera.data.ortho_scale)
    scene.render.filepath = f"{out}/{name}.png"
    bpy.ops.render.render(write_still=True)


for name in wanted:
    scene = clear()
    photograph(scene, build(name), name)
