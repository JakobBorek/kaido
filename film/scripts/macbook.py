"""A MacBook-like laptop for the launch film, modelled here, with a recording on its screen.

  Blender -b -P film/scripts/macbook.py -- SHOT OUT_DIR [--still FRAME] [--frames A B] [--samples N] [--half]

Shots are described at the bottom. The screen shows film/out/set/TAKE/%04d.jpg.
"""
import math, os, sys
import bpy
import mathutils
from mathutils import Vector

args = sys.argv[sys.argv.index("--") + 1:]
SHOT, OUT = args[0], args[1]
opt = lambda name, count=1: (args[args.index(name) + 1:args.index(name) + 1 + count] if name in args else None)
HERE = os.path.dirname(os.path.abspath(__file__))
SET = os.path.join(HERE, "..", "out", "set")
FONT = os.path.join(HERE, "..", "node_modules", "@fontsource-variable")

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
world = bpy.data.worlds.new("World"); scene.world = world
world.use_nodes = True

# Centimetres. A 14-inch body.
W, D, H = 31.26, 22.12, 0.95
LID = 0.42
SCREEN_W = 30.2
SCREEN_H = SCREEN_W * 982 / 1512
RADIUS = 1.15


def material(name, color, metallic=0.0, rough=0.5, emission=None, strength=1.0, coat=0.0):
    m = bpy.data.materials.new(name); m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (*color, 1)
    b.inputs["Metallic"].default_value = metallic
    b.inputs["Roughness"].default_value = rough
    if coat: b.inputs["Coat Weight"].default_value = coat; b.inputs["Coat Roughness"].default_value = 0.03
    if emission: b.inputs["Emission Color"].default_value = (*emission, 1); b.inputs["Emission Strength"].default_value = strength
    return m


ALU = material("aluminium", (0.60, 0.61, 0.635), 1.0, 0.34)
# No grain: real metal has one, but in a film it shows up as tiny black dots.
WELL = material("well", (0.012, 0.012, 0.014), 0.0, 0.55)
KEY = material("key", (0.010, 0.010, 0.012), 0.0, 0.5)
KEY.node_tree.nodes["Principled BSDF"].inputs["Specular IOR Level"].default_value = 0.22
LEGEND = material("legend", (0.75, 0.77, 0.8), 0.0, 0.5, (0.9, 0.93, 1.0), 0.55)
GLOW = material("glow", (0.01, 0.06, 0.5), 0.0, 0.6, (0.10, 0.42, 1.0), 0.0)
BEZEL = material("bezel", (0.001, 0.001, 0.0015), 0.0, 0.22)
# Black glass. In a bright room the usual reflection would make it grey.
BEZEL.node_tree.nodes["Principled BSDF"].inputs["Specular IOR Level"].default_value = 0.12
RUBBER = material("rubber", (0.02, 0.02, 0.022), 0.0, 0.8)
PAD = material("pad", (0.56, 0.57, 0.595), 1.0, 0.30)


def slab(name, w, d, h, r, mat, bevel=0.06, segments=16, parent=None, location=(0, 0, 0)):
    """A box with round corners seen from above, and softened edges. Its origin is the middle of the underside."""
    points = []
    for cx, cy, start in ((w / 2 - r, d / 2 - r, 0), (-w / 2 + r, d / 2 - r, 90), (-w / 2 + r, -d / 2 + r, 180), (w / 2 - r, -d / 2 + r, 270)):
        for step in range(segments + 1):
            a = math.radians(start + 90 * step / segments)
            points.append((cx + r * math.cos(a), cy + r * math.sin(a)))
    n = len(points)
    verts = [(x, y, 0) for x, y in points] + [(x, y, h) for x, y in points]
    faces = [tuple(range(n - 1, -1, -1)), tuple(range(n, 2 * n))] + [(i, (i + 1) % n, n + (i + 1) % n, n + i) for i in range(n)]
    mesh = bpy.data.meshes.new(name); mesh.from_pydata(verts, [], faces); mesh.update()
    ob = bpy.data.objects.new(name, mesh); scene.collection.objects.link(ob)
    mesh.materials.append(mat)
    if bevel:
        mod = ob.modifiers.new("Bevel", "BEVEL"); mod.width = bevel; mod.segments = 4; mod.limit_method = "ANGLE"; mod.angle_limit = math.radians(50)
    for p in mesh.polygons: p.use_smooth = True
    sm = ob.modifiers.new("Normals", "WEIGHTED_NORMAL"); sm.keep_sharp = False
    ob.location = location
    if parent: ob.parent = parent
    return ob


def plane(name, w, d, mat, r=0.0, parent=None, location=(0, 0, 0), notch=None):
    """Flat, facing up, with round corners and texture coordinates over the whole."""
    segments = 14; points = []
    corners = ((w / 2 - r, d / 2 - r, 0, r), (-w / 2 + r, d / 2 - r, 90, r), (-w / 2 + 0, -d / 2 + 0, 180, 0), (w / 2, -d / 2, 270, 0)) if notch is not None else \
        ((w / 2 - r, d / 2 - r, 0, r), (-w / 2 + r, d / 2 - r, 90, r), (-w / 2 + r, -d / 2 + r, 180, r), (w / 2 - r, -d / 2 + r, 270, r))
    for number, (cx, cy, start, rr) in enumerate(corners):
        for step in range(segments + 1 if rr else 1):
            a = math.radians(start + 90 * step / segments)
            points.append((cx + rr * math.cos(a), cy + rr * math.sin(a)))
        if notch and number == 0:
            # From right to left: a small round corner into the notch, down, its two big round corners, and up again.
            nw, nh, small, big = notch; top = d / 2; half = []
            half += [(nw / 2 + small - small * math.sin(math.radians(t)), top - small + small * math.cos(math.radians(t))) for t in range(0, 91, 15)]
            half += [(nw / 2 - big + big * math.cos(math.radians(t)), top - nh + big - big * math.sin(math.radians(t))) for t in range(0, 91, 10)]
            points += half + [(-x, y) for x, y in reversed(half)]
    mesh = bpy.data.meshes.new(name); mesh.from_pydata([(x, y, 0) for x, y in points], [], [tuple(range(len(points)))])
    uv = mesh.uv_layers.new(name="UV")
    for loop in mesh.loops:
        x, y, _ = mesh.vertices[loop.vertex_index].co
        uv.data[loop.index].uv = (x / w + 0.5, y / d + 0.5)
    mesh.update(); mesh.materials.append(mat)
    ob = bpy.data.objects.new(name, mesh); scene.collection.objects.link(ob); ob.location = location
    if parent: ob.parent = parent
    return ob


FONTS = {}
def font(path):
    if path not in FONTS: FONTS[path] = bpy.data.fonts.load(path)
    return FONTS[path]
SF = "/System/Library/Fonts/SFNS.ttf"
# Letters of a variable font overlap in themselves, which Blender fills wrongly. The marks are fine.
PLAIN = "/System/Library/Fonts/HelveticaNeue.ttc"


def label(text, size, x, y, z, parent, face=PLAIN, align="CENTER"):
    curve = bpy.data.curves.new("t", "FONT"); curve.body = text; curve.size = size; curve.align_x = align; curve.align_y = "CENTER"
    try: curve.font = font(face)
    except Exception: pass
    curve.materials.append(LEGEND)
    ob = bpy.data.objects.new("t", curve); scene.collection.objects.link(ob); ob.location = (x, y, z); ob.parent = parent
    return ob


mac = bpy.data.objects.new("mac", None); scene.collection.objects.link(mac)
base = slab("base", W, D, H, RADIUS, ALU, 0.11, parent=mac, location=(0, 0, 0.12))
for x in (-W / 2 + 2.6, W / 2 - 2.6):
    for y in (-D / 2 + 2.2, D / 2 - 2.2): slab("foot", 2.0, 2.0, 0.14, 0.98, RUBBER, 0.02, parent=mac, location=(x, y, 0))
TOP = 0.12 + H

# Cut-outs: the well the keys sit in, and the notch to open the lid with.
def cut(target, tool, soft=True):
    mod = target.modifiers.new("Cut", "BOOLEAN"); mod.object = tool; mod.operation = "DIFFERENCE"; mod.solver = "EXACT"
    # Before the bevel, so the new edges are softened as well. After it, they stay crisp: a softened edge far away is thinner than a
    # pixel and turns into a dashed line.
    if soft: target.modifiers.move(len(target.modifiers) - 1, 0)
    else: target.modifiers.move(len(target.modifiers) - 1, [m.type for m in target.modifiers].index("BEVEL") + 1)
    tool.hide_render = True; tool.hide_viewport = True

KEYS_W, KEYS_D = 27.4, 10.95
KEYS_Y = 3.95
well = slab("wellcut", KEYS_W, KEYS_D, 0.4, 0.42, WELL, 0, parent=mac, location=(0, KEYS_Y, TOP - 0.14)); cut(base, well, soft=False)
scoop = slab("scoop", 5.2, 0.9, 0.4, 0.4, WELL, 0, parent=mac, location=(0, -D / 2 - 0.12, TOP - 0.13)); cut(base, scoop)
plane("floor", KEYS_W - 0.02, KEYS_D - 0.02, WELL, 0.4, mac, (0, KEYS_Y, TOP - 0.135))
slab("pad", 13.1, 8.05, 0.012, 0.55, PAD, 0.006, parent=mac, location=(0, -6.35, TOP + 0.0005))
# The speakers' fine holes, as one dark grain on each side.
HOLES = material("holes", (0.05, 0.05, 0.055), 0.2, 0.7)
grid = bpy.data.meshes.new("grid"); verts, faces = [], []
for side in (-1, 1):
    for row in range(48):
        for col in range(5):
            x = side * (KEYS_W / 2 + 0.52 + col * 0.215 + (0.1 if row % 2 else 0)); y = KEYS_Y - KEYS_D / 2 + 0.25 + row * 0.222
            if abs(x) > W / 2 - 0.35: continue
            start = len(verts)
            verts += [(x + 0.042 * math.cos(math.tau * k / 8), y + 0.042 * math.sin(math.tau * k / 8), 0) for k in range(8)]
            faces.append(tuple(range(start, start + 8)))
grid.from_pydata(verts, [], faces); grid.materials.append(HOLES)
holes = bpy.data.objects.new("grid", grid); scene.collection.objects.link(holes); holes.parent = mac; holes.location = (0, 0, TOP + 0.002)

# The keyboard: rows from the top, each key as (label, width). One unit is a letter key with its gap.
UNIT = 1.86
GAP = 0.27
rows = [
    [("esc", 1.5)] + [(f"F{n}", 1) for n in range(1, 13)] + [("", 1)],
    [("`", 1)] + [(c, 1) for c in "1234567890-="] + [("delete", 1.5)],
    [("tab", 1.5)] + [(c, 1) for c in "QWERTYUIOP[]\\"],
    [("caps lock", 1.75)] + [(c, 1) for c in "ASDFGHJKL;'"] + [("return", 1.75)],
    [("shift", 2.27)] + [(c, 1) for c in "ZXCVBNM,./"] + [("shift ", 2.23)],
]
keys = {}
key_h = 0.115
pitch_y = (KEYS_D - 0.34) / 6
def key(name, x, y, w, d):
    ob = slab("key " + name, w, d, key_h, 0.16, KEY, 0.035, 6, mac, (x, y, TOP - 0.10)); keys[name] = ob
    return ob
total = 14.5
for r, row in enumerate(rows):
    y = KEYS_Y + KEYS_D / 2 - 0.17 - pitch_y * (r + 0.5); x = -total * UNIT / 2
    x = -(sum(w for _, w in row) * UNIT) / 2
    for name, w in row:
        cx = x + w * UNIT / 2; kw = w * UNIT - GAP
        ob = key(name or "power", cx, y, kw, pitch_y - GAP)
        big = len(name) == 1
        if name.startswith("F") and len(name) > 1: label(name, 0.36, 0, 0, key_h + 0.004, ob)
        elif big: label(name, 0.72 if name.isalpha() else 0.62, 0, 0, key_h + 0.004, ob)
        elif name.strip(): label(name.strip(), 0.40, -kw / 2 + 0.2 if cx < 0 else kw / 2 - 0.2, -(pitch_y - GAP) / 2 + 0.32, key_h + 0.004, ob, align="LEFT" if cx < 0 else "RIGHT")
        x += w * UNIT
y = KEYS_Y + KEYS_D / 2 - 0.17 - pitch_y * 5.5; x = -total * UNIT / 2
last = [("fn", 1), ("control", 1), ("option", 1), ("command", 1.25), ("space", 5), ("command ", 1.25), ("option ", 1)]
marks = {"control": "⌃", "option": "⌥", "command": "⌘"}
for name, w in last:
    cx = x + w * UNIT / 2; kw = w * UNIT - GAP; kd = pitch_y - GAP; ob = key(name, cx, y, kw, kd)
    if name.strip() in marks:
        side = -1 if cx < 0 else 1
        label(name.strip(), 0.36, side * (kw / 2 - 0.18), -kd / 2 + 0.30, key_h + 0.004, ob, align="LEFT" if side < 0 else "RIGHT")
        label(marks[name.strip()], 0.5, -side * (kw / 2 - 0.36), kd / 2 - 0.36, key_h + 0.004, ob, SF)
    elif name == "fn": label("fn", 0.36, kw / 2 - 0.2, kd / 2 - 0.34, key_h + 0.004, ob, align="RIGHT")
    x += w * UNIT
half = (pitch_y - GAP - 0.05) / 2
for name, dx, dy in (("left", 0, -1), ("up", 1, 1), ("down", 1, -1), ("right", 2, -1)):
    ob = key(name, x + UNIT * (dx + 0.5), y + dy * (half + 0.05) / 2, UNIT - GAP, half)
    tri = bpy.data.meshes.new("tri"); a = {"left": 180, "up": 90, "down": 270, "right": 0}[name]
    tri.from_pydata([(0.15 * math.cos(math.radians(a + t)), 0.15 * math.sin(math.radians(a + t)), 0) for t in (0, 125, 235)], [], [(0, 1, 2)]); tri.materials.append(LEGEND)
    t = bpy.data.objects.new("tri", tri); scene.collection.objects.link(t); t.parent = ob; t.location = (0, 0, key_h + 0.004)

# The lid turns around the hinge. In its own space the screen faces +Z and the hinge is at y = 0.
hinge = bpy.data.objects.new("hinge", None); scene.collection.objects.link(hinge); hinge.parent = mac
hinge.location = (0, D / 2 - 0.35, TOP + 0.10)
lid = slab("lid", W, D - 0.25, LID, RADIUS, ALU, 0.10, parent=hinge, location=(0, (D - 0.25) / 2, -LID))
plane("bezel", W - 0.34, D - 0.55, BEZEL, RADIUS - 0.15, hinge, (0, (D - 0.25) / 2, 0.012))
bar = slab("hingebar", 24.5, 0.55, 0.42, 0.2, BEZEL, 0.05, parent=mac, location=(0, D / 2 - 0.32, TOP - 0.14))
picture = bpy.data.materials.new("screen"); picture.use_nodes = True
n = picture.node_tree.nodes; l = picture.node_tree.links; n.clear()
out = n.new("ShaderNodeOutputMaterial"); mix = n.new("ShaderNodeAddShader"); emit = n.new("ShaderNodeEmission"); gloss = n.new("ShaderNodeBsdfGlossy"); image = n.new("ShaderNodeTexImage")
gloss.inputs["Roughness"].default_value = 0.10; gloss.inputs["Color"].default_value = (0.012, 0.012, 0.014, 1)
l.new(image.outputs["Color"], emit.inputs["Color"]); l.new(emit.outputs[0], mix.inputs[0]); l.new(gloss.outputs[0], mix.inputs[1]); l.new(mix.outputs[0], out.inputs[0])
image.interpolation = "Cubic"; image.extension = "EXTEND"
# As on the real one: hardly any frame above, more of it below.
screen_y = 1.42 + SCREEN_H / 2
plane("screen", SCREEN_W, SCREEN_H, picture, 0.5, hinge, (0, screen_y, 0.022), notch=(3.72, 0.66, 0.10, 0.20))
# The camera in the middle of the notch: hardly to be seen, as on the real one.
def disc(name, radius, mat, location):
    mesh = bpy.data.meshes.new(name); mesh.from_pydata([(radius * math.cos(math.tau * k / 40), radius * math.sin(math.tau * k / 40), 0) for k in range(40)], [], [tuple(range(40))]); mesh.materials.append(mat)
    ob = bpy.data.objects.new(name, mesh); scene.collection.objects.link(ob); ob.parent = hinge; ob.location = location; return ob
eye_y = screen_y + SCREEN_H / 2 - 0.27
disc("eye", 0.115, material("eye", (0.006, 0.007, 0.012), 0.0, 0.25), (0, eye_y, 0.014)); disc("pupil", 0.045, material("pupil", (0.012, 0.018, 0.05), 0.0, 0.12), (0, eye_y, 0.016))

# The table and the light.
def srgb(code):
    c = [int(code[i:i + 2], 16) / 255 for i in (1, 3, 5)]
    return tuple(x / 12.92 if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4 for x in c)
def backdrop(tree, colors, last):
    """Three soft fields of colour, as the camera sees them: they stay where they are while it moves, and drift a little."""
    new, link = tree.nodes.new, tree.links.new
    low, high, warm = [(*srgb(c), 1) for c in colors]
    place = new("ShaderNodeTexCoord"); parts = new("ShaderNodeSeparateXYZ"); link(place.outputs["Window"], parts.inputs[0])
    def math_(kind, a, b):
        node = new("ShaderNodeMath"); node.operation = kind
        for i, v in enumerate((a, b)):
            if isinstance(v, (int, float)): node.inputs[i].default_value = v
            elif v is not None: link(v, node.inputs[i])
        return node.outputs[0]
    def field(x, y, rx, ry, dx, dy):
        """1 in the middle and 0 outside, without an edge anywhere."""
        spot = []
        for axis, at, size, drift in (("X", x, rx, dx), ("Y", y, ry, dy)):
            node = new("ShaderNodeMath"); node.operation = "SUBTRACT"; link(parts.outputs[axis], node.inputs[0])
            for f, v in ((1, at - drift / 2), (last, at + drift / 2)): node.inputs[1].default_value = v; node.inputs[1].keyframe_insert("default_value", frame=f)
            spot.append(math_("POWER", math_("DIVIDE", node.outputs[0], size), 2))
        return math_("EXPONENT", math_("MULTIPLY", math_("ADD", *spot), -1.0), None)
    def mix_(factor, a, b):
        node = new("ShaderNodeMix"); node.data_type = "RGBA"; link(factor, node.inputs["Factor"])
        for name, v in (("A", a), ("B", b)):
            socket = next(i for i in node.inputs if i.name == name and i.type == "RGBA")
            if isinstance(v, tuple): socket.default_value = v
            else: link(v, socket)
        return next(o for o in node.outputs if o.type == "RGBA")
    up = new("ShaderNodeMapRange"); up.interpolation_type = "SMOOTHERSTEP"; up.inputs["From Min"].default_value = -0.05; up.inputs["From Max"].default_value = 1.0; link(parts.outputs["Y"], up.inputs["Value"])
    color = mix_(up.outputs[0], low, high)
    return mix_(field(0.84, 0.80, 0.46, 0.52, -0.10, 0.06), color, warm)
def room(colors, last, light_color):
    """Nothing but colour. What the laptop stands on has the same colours and only shows its soft shadow, so there's no table and no edge."""
    tree = world.node_tree; tree.nodes.clear(); new, link = tree.nodes.new, tree.links.new
    seen, lit, path, pick, out_ = new("ShaderNodeBackground"), new("ShaderNodeBackground"), new("ShaderNodeLightPath"), new("ShaderNodeMixShader"), new("ShaderNodeOutputWorld")
    link(backdrop(tree, colors, last), seen.inputs[0]); lit.inputs[0].default_value = (*light_color, 1); lit.inputs[1].default_value = 0.55
    link(path.outputs["Is Camera Ray"], pick.inputs[0]); link(lit.outputs[0], pick.inputs[1]); link(seen.outputs[0], pick.inputs[2]); link(pick.outputs[0], out_.inputs[0])
    m = bpy.data.materials.new("floor"); m.use_nodes = True; tree = m.node_tree; tree.nodes.clear(); new, link = tree.nodes.new, tree.links.new
    white, light_, value, ramp, mixed, emission, out_ = new("ShaderNodeBsdfDiffuse"), new("ShaderNodeShaderToRGB"), new("ShaderNodeRGBToBW"), new("ShaderNodeMapRange"), new("ShaderNodeMix"), new("ShaderNodeEmission"), new("ShaderNodeOutputMaterial")
    white.inputs[0].default_value = (0.8, 0.8, 0.8, 1); link(white.outputs[0], light_.inputs[0]); link(light_.outputs[0], value.inputs[0])
    ramp.interpolation_type = "SMOOTHSTEP"; ramp.inputs["From Min"].default_value = 0.0; ramp.inputs["From Max"].default_value = 0.62; link(value.outputs[0], ramp.inputs["Value"])
    # Far from the laptop there's no shadow, whatever the lamps do there. Otherwise the floor ends in a line.
    where, length, far = new("ShaderNodeNewGeometry"), new("ShaderNodeVectorMath"), new("ShaderNodeMapRange"); length.operation = "LENGTH"
    link(where.outputs["Position"], length.inputs[0]); link(length.outputs["Value"], far.inputs["Value"]); far.interpolation_type = "SMOOTHSTEP"
    far.inputs["From Min"].default_value = 20; far.inputs["From Max"].default_value = 46
    lit_ = new("ShaderNodeMath"); lit_.operation = "MAXIMUM"; link(ramp.outputs[0], lit_.inputs[0]); link(far.outputs[0], lit_.inputs[1])
    # The dark line where it touches the floor, from the distance to its outline. The lamps alone let it float.
    outline = new("ShaderNodeVectorMath"); outline.operation = "ABSOLUTE"; link(where.outputs["Position"], outline.inputs[0])
    beyond = new("ShaderNodeVectorMath"); beyond.operation = "SUBTRACT"; link(outline.outputs[0], beyond.inputs[0]); beyond.inputs[1].default_value = (W / 2 - 1.0, D / 2 - 1.0, 0)
    beside = new("ShaderNodeVectorMath"); beside.operation = "MAXIMUM"; link(beyond.outputs[0], beside.inputs[0]); beside.inputs[1].default_value = (0, 0, 0)
    gap = new("ShaderNodeVectorMath"); gap.operation = "LENGTH"; link(beside.outputs[0], gap.inputs[0])
    def number(kind, a, b):
        node = new("ShaderNodeMath"); node.operation = kind
        for i, v in enumerate((a, b)):
            if isinstance(v, (int, float)): node.inputs[i].default_value = v
            elif v is not None: link(v, node.inputs[i])
        return node.outputs[0]
    away = number("MAXIMUM", number("SUBTRACT", gap.outputs["Value"], 0.9), 0.0)
    touch = number("SUBTRACT", 1.0, number("ADD", number("MULTIPLY", number("EXPONENT", number("MULTIPLY", away, -1.5), None), 0.62), number("MULTIPLY", number("EXPONENT", number("MULTIPLY", away, -0.22), None), 0.30)))
    shown = number("MULTIPLY", lit_.outputs[0], touch)
    color = backdrop(tree, colors, last); deep = new("ShaderNodeMix"); deep.data_type = "RGBA"; deep.blend_type = "MULTIPLY"; deep.inputs["Factor"].default_value = 1
    sockets = lambda node: [i for i in node.inputs if i.type == "RGBA"]; result = lambda node: next(o for o in node.outputs if o.type == "RGBA")
    shade = srgb(colors[0]); top = max(shade); link(color, sockets(deep)[0]); sockets(deep)[1].default_value = (*[0.10 + 0.32 * c / top for c in shade], 1)
    mixed.data_type = "RGBA"; link(shown, mixed.inputs["Factor"]); link(result(deep), sockets(mixed)[0]); link(color, sockets(mixed)[1])
    link(result(mixed), emission.inputs[0]); link(emission.outputs[0], out_.inputs[0])
    mesh = bpy.data.meshes.new("floor"); mesh.from_pydata([(x, y, 0) for x, y in ((-900, -400), (900, -400), (900, 1600), (-900, 1600))], [], [(0, 1, 2, 3)]); mesh.materials.append(m)
    ob = bpy.data.objects.new("floor", mesh); scene.collection.objects.link(ob); return ob
def light(name, size, power, location, target, color=(1, 1, 1), size_y=None):
    data = bpy.data.lights.new(name, "AREA"); data.energy = power; data.color = color; data.shape = "RECTANGLE"; data.size = size; data.size_y = size_y or size
    ob = bpy.data.objects.new(name, data); scene.collection.objects.link(ob); ob.location = location
    ob.rotation_euler = (Vector(target) - Vector(location)).to_track_quat("-Z", "Y").to_euler(); return ob
camera = bpy.data.objects.new("camera", bpy.data.cameras.new("camera")); scene.collection.objects.link(camera); scene.camera = camera
camera.data.sensor_width = 36
focus = bpy.data.objects.new("focus", None); scene.collection.objects.link(focus)


def ease(t): return t * t * t * (t * (6 * t - 15) + 10)
def out_cubic(t): return 1 - (1 - t) ** 3
def between(a, b, t): return tuple(x + (y - x) * t for x, y in zip(a, b))

def look(at, frm, frame, lens):
    camera.location = frm; camera.rotation_euler = (Vector(at) - Vector(frm)).to_track_quat("-Z", "Y").to_euler()
    camera.data.lens = lens
    for path in ("location", "rotation_euler"): camera.keyframe_insert(path, frame=frame)
    camera.data.keyframe_insert("lens", frame=frame)

def screen_point(u, v, angle):
    """Where a spot of the screen is in the world: u to the right, v down, 0 to 1."""
    y = screen_y + SCREEN_H * (0.5 - v); a = math.radians(angle)
    return (SCREEN_W * (u - 0.5), hinge.location.y + y * math.cos(a), hinge.location.z + y * math.sin(a))

def set_lid(angle, frame=None):
    hinge.rotation_euler = (math.radians(angle), 0, 0)
    if frame is not None: hinge.keyframe_insert("rotation_euler", frame=frame)

def press(name, frames):
    """Down at each start, up again at each end."""
    ob = keys[name]; rest = TOP - 0.10
    for down, up in frames:
        for f, z in ((down - 3, rest), (down, rest - 0.075), (up, rest - 0.075), (up + 4, rest)): ob.location.z = z; ob.keyframe_insert("location", index=2, frame=f)

sys.path.insert(0, HERE); import timing
def show(take, brightness=1.0, still=False):
    """The recording on the laptop. Where it waits for somebody who's still talking, timing.py says which picture is seen."""
    folder = os.path.join(SET, take); files = sorted(f for f in os.listdir(folder) if f.endswith(".jpg"))
    emit.inputs["Strength"].default_value = brightness
    if still: image.image = bpy.data.images.load(os.path.join(folder, files[-1])); return
    count = LENGTHS[SHOT]; order = os.path.join(SET, "..", "order", f"{SHOT}-{os.getpid()}"); os.makedirs(order, exist_ok=True)
    for number, source in enumerate(timing.pictures(SHOT, count, len(files)), 1):
        link = os.path.join(order, f"{number:04d}.jpg")
        if os.path.lexists(link): os.remove(link)
        os.symlink(os.path.abspath(os.path.join(folder, files[source - 1])), link)
    image.image = bpy.data.images.load(os.path.join(order, "0001.jpg")); image.image.source = "SEQUENCE"
    user = image.image_user; user.frame_duration = count; user.frame_start = 1; user.frame_offset = 0; user.use_auto_refresh = True; user.use_cyclic = False

exec(open(os.path.join(HERE, "rocket.py")).read())
exec(open(os.path.join(HERE, "shots.py")).read())
end = SHOTS[SHOT]()
scene.frame_start, scene.frame_end = 1, end
scene.render.fps = 30
scene.render.resolution_x, scene.render.resolution_y = 1920, 1080
scene.render.resolution_percentage = 50 if "--half" in args else 100
scene.render.engine = "BLENDER_EEVEE_NEXT"
e = scene.eevee; e.taa_render_samples = int((opt("--samples") or ["8"])[0]); e.use_raytracing = True
e.ray_tracing_options.resolution_scale = (opt("--rays") or ["2"])[0]; e.ray_tracing_options.trace_max_roughness = 0.6
e.use_shadows = True
# Only where something moves fast. It doubles the time.
scene.render.use_motion_blur = SHOT == "end" and "--still" not in args; scene.render.motion_blur_shutter = 0.4; e.motion_blur_steps = 2
scene.view_settings.view_transform = "Standard"; scene.view_settings.look = "None"
scene.render.image_settings.file_format = "JPEG"; scene.render.image_settings.quality = 96
# The shadows of the big soft lights are grainy, which looks like tiny black dots on the metal. Softened over the samples, and with
# a narrow pixel filter (a wide one smears the noise, and then the denoiser takes it for a pattern), nothing of it is left.
for light in bpy.data.lights: light.use_shadow_jitter = True; light.shadow_jitter_overblur = 20
e.shadow_ray_count = 1; e.shadow_step_count = 6; scene.render.filter_size = 0.6
# Blur from the lens as part of every sample, for the same reason.
e.use_bokeh_jittered = True; e.bokeh_overblur = 5
# Reflections in dull metal are noisy, which looks like tiny black dots. A denoiser takes them out; what's on the laptop's screen
# has no noise and is laid over it untouched, so every letter stays sharp.
# Its price: the narrow filter leaves steps in thin bright edges. "--edges" renders the same with a normal filter and all the grain,
# quickly, and edges.py takes nothing but the edges from it.
if "--edges" in args: scene.render.filter_size = 1.2; e.use_bokeh_jittered = False
else:
    layer = scene.view_layers[0]; layer.use_pass_normal = True; layer.use_pass_diffuse_color = True; layer.use_pass_cryptomatte_object = True
    scene.use_nodes = True; tree = scene.node_tree; tree.nodes.clear(); scene.render.compositor_device = "GPU"
    source = tree.nodes.new("CompositorNodeRLayers"); clean = tree.nodes.new("CompositorNodeDenoise"); clean.use_hdr = True
    # The pictures that help it have no noise themselves, so they need no cleaning. Saves a third of the time.
    clean.prefilter = "NONE"
    mask = tree.nodes.new("CompositorNodeCryptomatteV2"); mask.source = "RENDER"; mask.scene = scene; mask.matte_id = "screen"
    over = tree.nodes.new("CompositorNodeMixRGB"); final = tree.nodes.new("CompositorNodeComposite")
    tree.links.new(source.outputs["Image"], clean.inputs["Image"]); tree.links.new(source.outputs["Normal"], clean.inputs["Normal"]); tree.links.new(source.outputs["DiffCol"], clean.inputs["Albedo"])
    tree.links.new(source.outputs["Image"], mask.inputs["Image"]); tree.links.new(mask.outputs["Matte"], over.inputs[0])
    tree.links.new(clean.outputs["Image"], over.inputs[1]); tree.links.new(source.outputs["Image"], over.inputs[2]); tree.links.new(over.outputs[0], final.inputs[0])
# Where the laptop's screen is in every picture, for smooth.py. Renders nothing.
if "--corners" in args:
    import json
    from bpy_extras.object_utils import world_to_camera_view
    glass, places = bpy.data.objects["screen"], []
    for frame in range(1, end + 1):
        scene.frame_set(frame); shape = glass.evaluated_get(bpy.context.evaluated_depsgraph_get())
        xs, ys = [[c[i] for c in shape.bound_box] for i in (0, 1)]; z = max(c[2] for c in shape.bound_box)
        spots = [world_to_camera_view(scene, scene.camera, shape.matrix_world @ mathutils.Vector((x, y, z)))
                 for x, y in ((min(xs), min(ys)), (max(xs), min(ys)), (max(xs), max(ys)), (min(xs), max(ys)))]
        places.append([[round(p.x * 1920, 1), round((1 - p.y) * 1080, 1)] for p in spots] if all(p.z > 0 for p in spots) else None)
    os.makedirs(OUT, exist_ok=True); json.dump(places, open(os.path.join(OUT, f"{SHOT}.json"), "w")); sys.exit()
os.makedirs(OUT, exist_ok=True)
still = opt("--still")
if still:
    for f in still[0].split(","):
        scene.frame_set(int(f)); scene.render.filepath = os.path.join(OUT, f"{SHOT}-{int(f):04d}.jpg"); bpy.ops.render.render(write_still=True)
else:
    frames = opt("--frames", 2)
    if frames: scene.frame_start, scene.frame_end = map(int, frames)
    scene.render.filepath = os.path.join(OUT, SHOT, ""); bpy.ops.render.render(animation=True)
