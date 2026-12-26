# Renders each gun from its right side, with a clear background, in soft light from above:
#   blender -b -P games/mokaa/tools/gun-pictures.py -- <guns.json> <materials folder> <out folder> [<gun>...]
# guns.json comes from `importer guns`.
import json
import math
import os
import sys

import bpy

sys.path.append(os.path.dirname(__file__))
from gun_mesh import METRES, build

given = sys.argv[sys.argv.index("--") + 1:]
shapes, materials, out = given[:3]
guns = json.load(open(shapes))
wanted = given[3:] or list(guns)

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
    photograph(scene, build(name, guns[name], [steel(METRES[name]), wood(METRES[name])]), name)
