"""Makes the rifle that everybody carries: an Egyptian Maadi, out of numbers and noise and nothing else. From the folder of kengi:

    blender -b --python-exit-code 1 -P games/madd/tools/rifle/rifle.py -- local/rifle/maadi.json games/madd/materials/maadi
    engine/kengi run games/madd rifle local/rifle/maadi.json games/madd/shapes

The first writes all triangles and the pictures that lie on them, in about two minutes, and the second makes shapes of the triangles. With a third
word after `--` the first also keeps what it made as a .blend, to look at. None of that is in git."""
import json
import math
import sys
from pathlib import Path

import bpy

sys.path.append(str(Path(__file__).resolve().parent))
import looks
import pieces
from forms import joined, place, settle

WIDE = 4096
# So much is left of the triangles of a rifle that somebody else holds.
FAR = 0.16
# Which pieces are one thing, where its zero is, and how many pixels a piece gets, against one that is seen from as near as the receiver.
THINGS = {
    "rifle": ((0, 0, 0), {
        "stock": ("wood", 0.62), "grip": ("wood", 0.7), "lower_handguard": ("wood", 1), "upper_handguard": ("wood", 1.05), "butt_plate": ("steel", 0.5),
        "tang": ("forged", 1), "receiver": ("steel", 1.15), "rivets": ("steel", 1), "cover": ("steel", 1.2), "selector": ("steel", 0.9),
        "trigger_guard": ("steel", 0.7), "rear_sight": ("forged", 1.7), "marks": ("white", 2), "stamps": ("stamped", 1),
        "handguard_metal": ("forged", 0.9), "rear_loop": ("steel", 0.5), "gas_works": ("forged", 0.85), "barrel": ("steel", 0.6),
        "front_sight": ("forged", 1.1), "muzzle": ("forged", 0.8),
    }),
    "rifleBolt": ((0, 0, 0), {"bolt": ("bright", 0.9)}),
    "rifleMagazine": (pieces.MAGAZINE_HOOK, {"magazine": ("magazine", 0.95), "cases": ("brass", 0.6), "bullets": ("copper", 0.6)}),
    "rifleTrigger": (pieces.TRIGGER_AXIS, {"trigger": ("steel", 0.8)}),
    "emptyCase": (pieces.EMPTY_CASE, {"empty": ("brass", 0.6)}),
}


def build(known):
    """All things, each with its pictures laid out but not yet beside each other."""
    things = {}
    for name, (zero, made_of) in THINGS.items():
        parts = []
        for piece, (look, pixels) in made_of.items():
            part = joined(piece, getattr(pieces, piece)())
            part.data.materials.clear()
            part.data.materials.append(known[look].material)
            unfold(part, pixels)
            parts.append(part)
        things[name] = joined(name, parts)
    return things


def unfold(thing, pixels):
    """Cuts its skin into flat parts that are as large as they really are, times `pixels`."""
    choose([thing])
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.smart_project(angle_limit=math.radians(58), island_margin=0)
    bpy.ops.uv.average_islands_scale()
    bpy.ops.object.mode_set(mode="OBJECT")

    mesh, layer = thing.data, thing.data.uv_layers.active.data
    real = sum(face.area for face in mesh.polygons)
    flat = sum(area_of([layer[corner].uv for corner in face.loop_indices]) for face in mesh.polygons)
    larger = pixels * math.sqrt(real / flat)
    for corner in layer:
        corner.uv *= larger


def area_of(corners):
    return abs(sum(a.x * b.y - b.x * a.y for a, b in zip(corners, corners[1:] + corners[:1]))) / 2


def choose(things):
    bpy.ops.object.select_all(action="DESELECT")
    for thing in things:
        thing.select_set(True)
    bpy.context.view_layer.objects.active = things[0]


def lay_out(things):
    choose(things)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.select_all(action="SELECT")
    bpy.ops.uv.pack_islands(rotate=True, scale=True, margin_method="FRACTION", margin=3 / WIDE, shape_method="CONCAVE")
    bpy.ops.object.mode_set(mode="OBJECT")


def take_pictures(things, known, folder):
    """Of all things at once, because each time takes long, however little there is to see."""
    folder.mkdir(parents=True, exist_ok=True)
    (folder / "about.json").write_text(json.dumps({"wide": 1.0, "rows": True}))
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.device = "GPU" if has_fast_card() else "CPU"
    choose(things)
    bpy.ops.object.duplicate()
    whole = joined("whole", bpy.context.selected_objects)
    for thing in things:
        thing.hide_render = True
    for name in ("color", "rough", "metal", "normal", "shade"):
        picture = bpy.data.images.new(name, WIDE, WIDE)
        picture.colorspace_settings.name = "sRGB" if name == "color" else "Non-Color"
        for look in known.values():
            target = look.new("ShaderNodeTexImage", image=picture)
            look.tree.nodes.active = target
            {"normal": look.show_bumps, "shade": look.show_shade}.get(name, lambda: look.show_only(name))()
        scene.cycles.samples = 1 if name == "normal" else 8
        bpy.ops.object.bake(type="NORMAL" if name == "normal" else "EMIT", margin=6, use_clear=True)
        picture.filepath_raw, picture.file_format = str(folder / f"{name}.png"), "PNG"
        picture.save()
    bpy.data.objects.remove(whole)
    for thing in things:
        thing.hide_render = False
    for look in known.values():
        look.show()


def coarse(things):
    """All of them as one, for those who see it from a few metres away."""
    choose(things)
    bpy.ops.object.duplicate()
    whole = joined("far", bpy.context.selected_objects)
    fewer = whole.modifiers.new("fewer", "DECIMATE")
    fewer.ratio = FAR
    settle(whole)
    return whole


def has_fast_card():
    about = bpy.context.preferences.addons["cycles"].preferences
    about.compute_device_type = "OPTIX"
    about.get_devices()
    for device in about.devices:
        device.use = device.type == "OPTIX"
    return any(device.use for device in about.devices)


def triangles_of(thing, zero):
    """Corners as the engine has them: x to the right, y up and z back, where it looks, and its place on the picture from the left and from above."""
    mesh = thing.data
    mesh.calc_loop_triangles()
    zero, uvs = place(*zero), mesh.uv_layers.active.data
    known, corners, indices = {}, [], []
    for triangle in mesh.loop_triangles:
        for loop in triangle.loops:
            at = mesh.vertices[mesh.loops[loop].vertex_index].co - zero
            out, on = mesh.corner_normals[loop].vector, uvs[loop].uv
            corner = (at.x, at.z, -at.y, out.x, out.z, -out.y, on.x, 1 - on.y)
            corner = tuple(round(number, 6) for number in corner)
            if corner not in known:
                known[corner] = len(corners)
                corners.append(corner)
            indices.append(known[corner])
    return {"corners": corners, "indices": indices}


def main():
    words = sys.argv[sys.argv.index("--") + 1:]
    triangles, folder = Path(words[0]), Path(words[1])
    bpy.ops.wm.read_factory_settings(use_empty=True)

    known = looks.all_looks()
    things = build(known)
    lay_out(list(things.values()))
    take_pictures(list(things.values()), known, folder)

    made = {name: triangles_of(thing, THINGS[name][0]) for name, thing in things.items()}
    made["rifleFar"] = triangles_of(coarse([thing for name, thing in things.items() if name != "emptyCase"]), (0, 0, 0))
    triangles.parent.mkdir(parents=True, exist_ok=True)
    triangles.write_text(json.dumps(made))
    print({name: len(one["indices"]) // 3 for name, one in made.items()})
    if len(words) > 2:
        bpy.ops.wm.save_as_mainfile(filepath=str(Path(words[2]).resolve()))


main()
