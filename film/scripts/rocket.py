# The rocket from public/rocket.svg as a thing one could touch: same outline, same colours. Run by macbook.py, which has everything used here.
# It stands on its own middle, points up (+Z) and shows its window to -Y. One unit of the drawing is ROCKET_UNIT centimetres.
ROCKET_UNIT = 1 / 28

def bezier(points, count=16):
    a, b, c, d = points
    return [tuple((1 - t) ** 3 * a[i] + 3 * (1 - t) ** 2 * t * b[i] + 3 * (1 - t) * t * t * c[i] + t ** 3 * d[i] for i in (0, 1)) for t in (k / count for k in range(count + 1))]

def make_rocket():
    root = bpy.data.objects.new("rocket", None); scene.collection.objects.link(root)
    u = ROCKET_UNIT; middle = 118
    gloss_ = lambda name, code, rough=0.28: material(name, srgb(code), 0.0, rough, coat=0.6)
    cream, red, gold, steel, glass = gloss_("cream", "#F7EBD8"), gloss_("rocketred", "#E2392F"), gloss_("gold", "#F0AE33", 0.22), material("steel", srgb("#6B7382"), 0.9, 0.35), material("glass", srgb("#2C93CB"), 0.0, 0.06, coat=1.0)
    def add(name, verts, faces, mat, smooth=True):
        mesh = bpy.data.meshes.new(name); mesh.from_pydata(verts, [], faces); mesh.update(); mesh.materials.append(mat)
        for p in mesh.polygons: p.use_smooth = smooth
        ob = bpy.data.objects.new(name, mesh); scene.collection.objects.link(ob); ob.parent = root; return ob
    def lathe(name, profile, mat, sides=64):
        verts = [(r * u * math.cos(math.tau * k / sides), r * u * math.sin(math.tau * k / sides), (middle - y) * u) for r, y in profile for k in range(sides)]
        faces = [(i * sides + k, i * sides + (k + 1) % sides, (i + 1) * sides + (k + 1) % sides, (i + 1) * sides + k) for i in range(len(profile) - 1) for k in range(sides)]
        return add(name, verts, faces, mat)
    hull = [(x - 80, y) for x, y in bezier([(80, 8), (112, 38), (122, 84), (118, 126)], 40) + bezier([(118, 126), (116, 152), (109, 172), (102, 187)], 24)[1:]]
    hull[0] = (0.05, 8)
    def part(top, bottom, grow=0.0):
        inside = [(r + grow, y) for r, y in hull if top <= y <= bottom]
        def at(y):
            for (r1, y1), (r2, y2) in zip(hull, hull[1:]):
                if y1 <= y <= y2: return r1 + (r2 - r1) * (y - y1) / max(y2 - y1, 1e-6)
            return hull[-1][0]
        return ([(at(top) + grow, top)] if top > 8 else []) + inside + [(at(bottom) + grow, bottom)]
    lathe("nose", part(8, 66), red); lathe("band", part(66, 73, 0.9), gold); lathe("hull", part(73, 150), cream); lathe("belt", part(150, 164, 0.7), red); lathe("tail", part(164, 187), cream)
    lathe("nozzle", [(17, 185), (19, 188), (25, 200), (22, 201), (15, 190), (0.1, 190)], steel)
    # Fins: left and right as in the drawing, and one behind.
    outline = bezier([(115, 124), (137, 138), (149, 163), (146, 206)], 14) + bezier([(146, 206), (135, 189), (120, 181), (101, 180)], 12)[1:]
    n = len(outline)
    for number, angle in enumerate((0, 180, 90)):
        verts = [((x - 80) * u, side * 3.2 * u, (middle - y) * u) for side in (-1, 1) for x, y in outline]
        faces = [tuple(range(n - 1, -1, -1)), tuple(range(n, 2 * n))] + [(i, (i + 1) % n, n + (i + 1) % n, n + i) for i in range(n)]
        fin = add(f"fin{number}", verts, faces, red); fin.rotation_euler = (0, 0, math.radians(angle))
        mod = fin.modifiers.new("Bevel", "BEVEL"); mod.width = 1.8 * u; mod.segments = 4; mod.limit_method = "ANGLE"
        fin.modifiers.new("Normals", "WEIGHTED_NORMAL")
    # The window, a little sunk into a golden ring.
    def ring(name, radius, thick, mat, y):
        verts, faces, a, b = [], [], 48, 16
        for i in range(a):
            for k in range(b):
                r = radius + thick * math.cos(math.tau * k / b); verts.append((r * u * math.cos(math.tau * i / a), y * u - thick * u * math.sin(math.tau * k / b), (middle - 105) * u + r * u * math.sin(math.tau * i / a)))
                faces.append((i * b + k, i * b + (k + 1) % b, ((i + 1) % a) * b + (k + 1) % b, ((i + 1) % a) * b + k))
        return add(name, verts, faces, mat)
    ring("rim", 20, 4.2, gold, -36.5)
    verts, faces, a, b = [(0, -43.5 * u, (middle - 105) * u)], [], 48, 8
    for j in range(1, b + 1):
        for i in range(a):
            r = 18.5 * j / b; verts.append((r * u * math.cos(math.tau * i / a), -(43.5 - 5.0 * (j / b) ** 2) * u, (middle - 105) * u + r * u * math.sin(math.tau * i / a)))
    faces += [(0, 1 + i, 1 + (i + 1) % a) for i in range(a)] + [(1 + (j - 1) * a + i, 1 + j * a + i, 1 + j * a + (i + 1) % a, 1 + (j - 1) * a + (i + 1) % a) for j in range(1, b) for i in range(a)]
    add("window", verts, faces, glass)
    # Fire in three layers, each brighter and shorter. They flicker by themselves.
    flames = []
    for name, wide, long_, code, strength, alpha in (("fire1", 21, 92, "#FF5A1E", 5, 0.55), ("fire2", 15, 66, "#FF9E2C", 9, 0.8), ("fire3", 8.5, 40, "#FFF3C4", 16, 1.0)):
        m = bpy.data.materials.new(name); m.use_nodes = True; tree = m.node_tree; tree.nodes.clear(); new, link = tree.nodes.new, tree.links.new
        shine, clear, mixer, out_, place, parts, fade, edge, times = new("ShaderNodeEmission"), new("ShaderNodeBsdfTransparent"), new("ShaderNodeMixShader"), new("ShaderNodeOutputMaterial"), new("ShaderNodeTexCoord"), new("ShaderNodeSeparateXYZ"), new("ShaderNodeMapRange"), new("ShaderNodeLayerWeight"), new("ShaderNodeMath")
        shine.inputs[0].default_value = (*srgb(code), 1); shine.inputs[1].default_value = strength
        link(place.outputs["Object"], parts.inputs[0]); link(parts.outputs["Z"], fade.inputs["Value"]); fade.inputs["From Min"].default_value = -long_ * u; fade.inputs["From Max"].default_value = -long_ * u * 0.35; fade.interpolation_type = "SMOOTHSTEP"
        edge.inputs["Blend"].default_value = 0.35; soft = new("ShaderNodeMath"); soft.operation = "SUBTRACT"; soft.inputs[0].default_value = 1.0; link(edge.outputs["Facing"], soft.inputs[1])
        times.operation = "MULTIPLY"; link(fade.outputs[0], times.inputs[0]); link(soft.outputs[0], times.inputs[1]); whole = new("ShaderNodeMath"); whole.operation = "MULTIPLY"; whole.inputs[1].default_value = alpha * 1.5; whole.use_clamp = True; link(times.outputs[0], whole.inputs[0])
        link(whole.outputs[0], mixer.inputs[0]); link(clear.outputs[0], mixer.inputs[1]); link(shine.outputs[0], mixer.inputs[2]); link(mixer.outputs[0], out_.inputs[0])
        m.surface_render_method = "BLENDED"
        profile = [(0.1, 0)] + [(wide * math.sin(math.pi * min(1, 0.32 + 0.68 * t) ) ** 0.8 * (1 - t) ** 0.35, long_ * t) for t in (k / 18 for k in range(19))] + [(0.05, long_)]
        sides = 40; verts = [(max(r, 0.05) * u * math.cos(math.tau * k / sides), max(r, 0.05) * u * math.sin(math.tau * k / sides), -y * u) for r, y in profile for k in range(sides)]
        faces = [(i * sides + k, i * sides + (k + 1) % sides, (i + 1) * sides + (k + 1) % sides, (i + 1) * sides + k) for i in range(len(profile) - 1) for k in range(sides)]
        flame = add(name, verts, faces, m); flame.location = (0, 0, (middle - 197) * u); flame.visible_shadow = False; flames.append(flame)
    lamp = bpy.data.lights.new("firelight", "POINT"); lamp.color = (1.0, 0.55, 0.22); lamp.energy = 0; lamp.shadow_soft_size = 2.0
    glow = bpy.data.objects.new("firelight", lamp); scene.collection.objects.link(glow); glow.parent = root; glow.location = (0, 0, (middle - 235) * u)
    return root, flames, lamp

def burn(flames, lamp, begin, end, power, seed=3):
    """The fire from one picture to another: it starts with a cough and then burns, never twice the same."""
    import random; dice = random.Random(seed)
    for number, flame in enumerate(flames):
        flame.scale = (0, 0, 0); flame.keyframe_insert("scale", frame=begin - 1)
        for f in range(begin, end + 1):
            age = (f - begin) / 10; size = min(1, age * 1.6) * (1.15 if 0.3 < age < 0.7 else 1.0)
            w = size * dice.uniform(0.9, 1.08); flame.scale = (w, w, size * dice.uniform(0.82, 1.18)); flame.keyframe_insert("scale", frame=f)
    lamp.energy = 0; lamp.keyframe_insert("energy", frame=begin - 1)
    for f in range(begin, end + 1): lamp.energy = power * min(1, (f - begin) / 8) * dice.uniform(0.75, 1.2); lamp.keyframe_insert("energy", frame=f)
