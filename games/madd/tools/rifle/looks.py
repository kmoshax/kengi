"""What the pieces are made of, as nodes of Blender: steel that was blued and is bare again at its edges, laminated wood under shellac, brass. All of
it is made from noise, with places in metres."""
import bpy

DUST = (0.24, 0.185, 0.125)


class Nodes:
    """Writes sums of pictures as sums, instead of node by node."""

    def __init__(self, name):
        self.material = bpy.data.materials.new(name)
        self.material.use_nodes = True
        self.tree = self.material.node_tree
        self.tree.nodes.clear()
        self.place = self.new("ShaderNodeNewGeometry").outputs["Position"]

    def new(self, kind, **settings):
        node = self.tree.nodes.new(kind)
        for name, value in settings.items():
            setattr(node, name, value)
        return node

    def put(self, socket, value):
        if isinstance(value, bpy.types.NodeSocket):
            self.tree.links.new(value, socket)
        elif isinstance(value, tuple) and len(value) == 3 and socket.type == "RGBA":
            socket.default_value = (*value, 1)
        else:
            socket.default_value = value

    def math(self, operation, *values):
        node = self.new("ShaderNodeMath", operation=operation)
        for socket, value in zip(node.inputs, values):
            self.put(socket, value)
        return node.outputs[0]

    def add(self, a, b):
        return self.math("ADD", a, b)

    def times(self, a, b):
        return self.math("MULTIPLY", a, b)

    def step(self, value, begin, end):
        """0 up to one number, 1 from the other on, and smooth between."""
        node = self.new("ShaderNodeMapRange", interpolation_type="SMOOTHSTEP", clamp=True)
        for name, one in (("Value", value), ("From Min", begin), ("From Max", end)):
            self.put(node.inputs[name], one)
        return node.outputs["Result"]

    def mix(self, a, b, part):
        node = self.new("ShaderNodeMix", data_type="RGBA")
        self.put(node.inputs["Factor"], part)
        self.put(node.inputs[6], a)
        self.put(node.inputs[7], b)
        return node.outputs[2]

    def between(self, a, b, part):
        node = self.new("ShaderNodeMix", data_type="FLOAT")
        self.put(node.inputs["Factor"], part)
        self.put(node.inputs[2], a)
        self.put(node.inputs[3], b)
        return node.outputs[0]

    def noise(self, size, detail=3, turn=(0, 0, 0), from_=(0, 0, 0)):
        """`size` is how large its spots are, in millimetres to the right, ahead and up. From 0 to 1, and 0.5 on average."""
        moved = self.new("ShaderNodeMapping")
        self.put(moved.inputs["Vector"], self.place)
        moved.inputs["Rotation"].default_value = turn
        moved.inputs["Location"].default_value = from_
        moved.inputs["Scale"].default_value = tuple(1000 / one for one in size)
        node = self.new("ShaderNodeTexNoise")
        self.put(node.inputs["Vector"], moved.outputs[0])
        node.inputs["Scale"].default_value = 1
        node.inputs["Detail"].default_value = detail
        return node.outputs["Factor"]

    def side(self, name):
        node = self.new("ShaderNodeSeparateXYZ")
        self.put(node.inputs[0], self.place)
        return node.outputs[name]

    def edges(self, reach=0.9):
        """1 on edges that stick out: where its skin would look another way if they were rounder, and nothing else is close."""
        rounder = self.new("ShaderNodeBevel", samples=8)
        rounder.inputs["Radius"].default_value = reach / 1000
        alike = self.new("ShaderNodeVectorMath", operation="DOT_PRODUCT")
        self.put(alike.inputs[0], rounder.outputs[0])
        self.put(alike.inputs[1], self.new("ShaderNodeNewGeometry").outputs["Normal"])
        turned = self.step(self.math("SUBTRACT", 1, alike.outputs["Value"]), 0.004, 0.16)
        return self.times(turned, self.step(self.corners(1.5), 0.45, 0.2))

    def corners(self, reach=5):
        """1 where dust stays."""
        node = self.new("ShaderNodeAmbientOcclusion", samples=16)
        node.inputs["Distance"].default_value = reach / 1000
        return self.math("SUBTRACT", 1, node.outputs["AO"])

    def scratches(self, much=1.0):
        """Thin lines in a few directions, more of them in some places than in others."""
        found = None
        for number, turn in enumerate(((0.3, 0.1, 0.15), (-0.5, 0.2, -0.3), (1.1, 0.4, 0.6), (0.05, 0, 0.02))):
            lines = self.step(self.noise((0.22, 16, 0.22), 1, turn, (number * 3.1, number, 0)), 0.735 - 0.02 * much, 0.79)
            places = self.step(self.noise((22, 30, 22), 2, from_=(number * 7.3, 0, number)), 0.5, 0.68)
            one = self.times(lines, places)
            found = one if found is None else self.math("MAXIMUM", found, one)
        return found

    def looks(self, color, rough, metal, height):
        """Heights are in millimetres. They are kept until the pictures are taken."""
        self.found = {"color": color, "rough": rough, "metal": metal}
        bump = self.new("ShaderNodeBump")
        bump.inputs["Strength"].default_value = 1
        bump.inputs["Distance"].default_value = 0.001
        self.put(bump.inputs["Height"], height)
        self.normal = bump.outputs["Normal"]
        return self

    def show(self):
        """The whole of it, for a look at it in Blender."""
        surface = self.new("ShaderNodeBsdfPrincipled")
        for name, value in (("Base Color", "color"), ("Roughness", "rough"), ("Metallic", "metal")):
            self.put(surface.inputs[name], self.found[value])
        self.put(surface.inputs["Normal"], self.normal)
        self.finish(surface.outputs[0])

    def show_only(self, name):
        """Only one of its numbers, as light."""
        light = self.new("ShaderNodeEmission")
        value = self.found[name]
        if isinstance(value, (int, float)):
            value = (value,) * 3
        self.put(light.inputs["Color"], value)
        self.finish(light.outputs[0])

    def show_shade(self, reach=30):
        light = self.new("ShaderNodeEmission")
        node = self.new("ShaderNodeAmbientOcclusion", samples=32)
        node.inputs["Distance"].default_value = reach / 1000
        self.put(light.inputs["Color"], node.outputs["AO"])
        self.finish(light.outputs[0])

    def show_bumps(self):
        surface = self.new("ShaderNodeBsdfDiffuse")
        self.put(surface.inputs["Normal"], self.normal)
        self.finish(surface.outputs[0])

    def finish(self, socket):
        end = next((node for node in self.tree.nodes if node.type == "OUTPUT_MATERIAL"), None) or self.new("ShaderNodeOutputMaterial")
        self.tree.links.new(socket, end.inputs["Surface"])


def steel(name, blued=(0.115, 0.12, 0.132), worn=0.0, bare=(0.31, 0.3, 0.285), rough=0.4):
    """`worn` moves how much of it has lost its blue."""
    n = Nodes(name)
    clouds = n.noise((38, 55, 38), 4)
    spots = n.noise((1.5, 2.1, 1.5), 6, from_=(4, 1, 2))
    fine = n.noise((0.35, 0.35, 0.35), 2)

    rubbed = n.add(n.times(n.edges(), 0.85), n.add(n.times(clouds, 0.62), n.times(spots, 0.5)))
    lost = n.step(rubbed, 0.98 - worn, 1.24 - worn)
    lines = n.scratches()
    lost = n.math("MAXIMUM", lost, n.times(lines, 0.55))

    browned = n.mix(blued, (0.12, 0.085, 0.06), n.step(n.noise((14, 18, 14), 4, from_=(9, 9, 0)), 0.56, 0.74))
    darker = n.mix(browned, tuple(0.74 * one for one in blued), n.step(spots, 0.42, 0.72))
    color = n.mix(darker, bare, lost)

    dust = n.times(n.step(n.add(n.corners(), n.times(spots, 0.35)), 0.4, 0.95), 0.55)
    haze = n.times(n.step(n.noise((26, 26, 26), 5, from_=(1, 7, 3)), 0.5, 0.8), 0.16)
    dust = n.math("MAXIMUM", dust, haze)
    color = n.mix(color, DUST, dust)

    dull = n.add(rough - 0.13, n.add(n.times(clouds, 0.2), n.times(fine, 0.08)))
    shown_rough = n.between(n.between(dull, 0.3, lost), 0.85, dust)
    metal = n.math("SUBTRACT", 1, dust)
    height = n.add(n.times(fine, 0.012), n.add(n.times(lines, -0.012), n.times(lost, -0.008)))
    return n.looks(color, shown_rough, metal, height)


def wood(name, light=(0.31, 0.098, 0.027), dark=(0.092, 0.022, 0.008)):
    """Thin sheets of beech glued on each other, whose edges show as lines like those on a map wherever the wood is round."""
    n = Nodes(name)
    bent = n.times(n.math("SUBTRACT", n.noise((60, 260, 60), 2), 0.5), 0.0075)
    small_bent = n.times(n.math("SUBTRACT", n.noise((9, 90, 9), 2, from_=(3, 0, 5)), 0.5), 0.0011)
    sheets = n.times(n.add(n.side("X"), n.add(bent, small_bent)), 1000 / 1.55)
    which = n.new("ShaderNodeTexWhiteNoise", noise_dimensions="1D")
    n.put(which.inputs["W"], n.math("FLOOR", sheets))
    within = n.math("FRACT", sheets)
    glue = n.math("MAXIMUM", n.step(within, 0.86, 0.97), n.step(n.math("SUBTRACT", 1, within), 0.93, 1.0))

    fibres = n.noise((0.5, 26, 0.5), 3)
    pores = n.step(n.noise((0.24, 7, 0.24), 1, from_=(2, 2, 2)), 0.6, 0.72)
    stains = n.noise((30, 70, 30), 4, from_=(5, 3, 1))

    tone = n.add(n.times(which.outputs["Value"], 0.5), n.add(n.times(fibres, 0.75), -0.15))
    color = n.mix(dark, light, tone)
    color = n.mix(color, tuple(0.42 * one for one in dark), n.times(glue, 0.62))
    color = n.mix(color, tuple(0.35 * one for one in dark), n.times(pores, 0.55))
    color = n.mix(color, tuple(0.45 * one for one in dark), n.times(n.step(stains, 0.52, 0.76), 0.6))

    rubbed = n.add(n.times(n.edges(1.6), 0.5), n.add(n.times(stains, 0.55), n.times(n.noise((3, 6, 3), 4, from_=(8, 1, 1)), 0.55)))
    lost = n.step(rubbed, 0.94, 1.12)
    lines = n.scratches(1.3)
    color = n.mix(color, (0.42, 0.235, 0.11), n.math("MAXIMUM", n.times(lost, 0.75), n.times(lines, 0.6)))
    dust = n.times(n.step(n.corners(4), 0.35, 0.9), 0.5)
    color = n.mix(color, DUST, dust)

    dents = n.step(n.noise((5, 7, 5), 1, from_=(6, 2, 9)), 0.68, 0.8)
    shown_rough = n.between(n.add(0.27, n.times(stains, 0.26)), 0.72, n.math("MAXIMUM", lost, n.math("MAXIMUM", lines, dust)))
    height = n.add(n.times(pores, -0.03), n.add(n.times(fibres, 0.025), n.add(n.times(lines, -0.05), n.add(n.times(dents, -0.16), n.times(glue, -0.012)))))
    return n.looks(color, shown_rough, 0.0, height)


def brass(name, color=(0.62, 0.41, 0.17)):
    n = Nodes(name)
    clouds, fine = n.noise((3, 6, 3), 4), n.noise((0.3, 2.5, 0.3), 2)
    shown = n.mix(color, tuple(0.45 * one for one in color), n.step(clouds, 0.45, 0.75))
    return n.looks(shown, n.add(0.2, n.times(clouds, 0.22)), 1.0, n.times(fine, 0.008))


def paint(name, color):
    n = Nodes(name)
    left = n.step(n.noise((0.7, 0.7, 0.7), 3), 0.36, 0.46)
    return n.looks(n.mix(tuple(0.25 * one for one in color), color, left), 0.7, 0.0, n.times(left, 0.02))


def all_looks():
    return {
        "steel": steel("steel"),
        "forged": steel("forged", blued=(0.095, 0.098, 0.106), rough=0.47, worn=0.05),
        "magazine": steel("magazine", blued=(0.092, 0.102, 0.12), worn=-0.08, rough=0.44),
        "bright": steel("bright", blued=(0.27, 0.262, 0.25), worn=0.22, rough=0.34),
        "wood": wood("wood"),
        "brass": brass("brass"),
        "copper": brass("copper", (0.62, 0.3, 0.17)),
        "white": paint("white", (0.62, 0.6, 0.54)),
        "stamped": paint("stamped", (0.02, 0.02, 0.022)),
    }
