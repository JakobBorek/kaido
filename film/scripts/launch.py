# The launch film: one shot, 33 seconds. Run by macbook.py, which has everything used here. Times are seconds, the same as in the recording
# (FilmSet, take "launch") and in film/src/film.json. DROP is the drop of the music: there the rocket has done its rounds and leaves the screen.
ANGLE = 74
FILM = json.load(open(os.path.join(HERE, "..", "src", "film.json")))
DROP = FILM["drop"]
def at(seconds): return round(seconds * 30) + 1

def spline(stations, t):
    """Through all stations (time, numbers…), without overshooting in time and soft at each."""
    times = [s[0] for s in stations]
    if t <= times[0]: return stations[0][1:]
    if t >= times[-1]: return stations[-1][1:]
    i = max(k for k, v in enumerate(times) if v <= t); a, b = stations[i], stations[i + 1]; span = b[0] - a[0]; u = (t - a[0]) / span
    def slope(k, n):
        if k == 0 or k == len(stations) - 1: return 0.0
        left, right = (stations[k][n] - stations[k - 1][n]) / (times[k] - times[k - 1]), (stations[k + 1][n] - stations[k][n]) / (times[k + 1] - times[k])
        return 0.0 if left * right <= 0 else 2 * left * right / (left + right)
    return tuple((2 * u ** 3 - 3 * u ** 2 + 1) * a[n] + (u ** 3 - 2 * u ** 2 + u) * span * slope(i, n) + (3 * u ** 2 - 2 * u ** 3) * b[n] + (u ** 3 - u ** 2) * span * slope(i + 1, n) for n in range(1, len(a)))

def cotton(name, below, above, strength=1.0):
    """Clouds and smoke: soft, without needing a lamp, brighter where they face up."""
    m = bpy.data.materials.new(name); m.use_nodes = True; tree = m.node_tree; tree.nodes.clear(); new, link = tree.nodes.new, tree.links.new
    where, parts, up, mixed, shine, out_ = new("ShaderNodeNewGeometry"), new("ShaderNodeSeparateXYZ"), new("ShaderNodeMapRange"), new("ShaderNodeMix"), new("ShaderNodeEmission"), new("ShaderNodeOutputMaterial")
    link(where.outputs["Normal"], parts.inputs[0]); link(parts.outputs["Z"], up.inputs["Value"]); up.inputs["From Min"].default_value = -0.9; up.inputs["From Max"].default_value = 0.8; up.interpolation_type = "SMOOTHSTEP"
    mixed.data_type = "RGBA"; link(up.outputs[0], mixed.inputs["Factor"]); a, b = [i for i in mixed.inputs if i.type == "RGBA"]; a.default_value = (*srgb(below), 1); b.default_value = (*srgb(above), 1)
    link(next(o for o in mixed.outputs if o.type == "RGBA"), shine.inputs[0]); shine.inputs[1].default_value = strength; link(shine.outputs[0], out_.inputs[0]); return m

def ball(name, mat, detail=4):
    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=detail, radius=1); ob = bpy.context.object; mesh = ob.data; mesh.name = name; mesh.materials.append(mat)
    for p in mesh.polygons: p.use_smooth = True
    bpy.data.objects.remove(ob); return mesh

def launch():
    last = FILM["length"]; dice = random.Random(11)
    sky = FILM["skies"]
    room([(1, sky[0]), (at(8.7), sky[0]), (at(9.9), sky[1]), (at(16.6), sky[1]), (at(17.9), sky[2]), (at(DROP - 0.3), sky[2]), (at(DROP + 1.2), sky[3]), (at(DROP + 3.4), sky[4]), (last, sky[4])], last, (0.98, 0.93, 0.92))
    light("back", 60, 24000, (6, 62, 46), (0, 8, 4), (0.95, 0.97, 1.0), 10); light("top", 60, 52000, (-12, -6, 70), (0, 0, 0), (1.0, 0.99, 0.97), 44)
    light("warm", 26, 12000, (58, 6, 30), (0, 2, 4), srgb(FILM["skies"][0][2]), 40)
    set_lid(ANGLE); show("launch", last)

    # The rocket. First it lies exactly on its drawing, behind the glass, and comes out through it. It turns once, does its rounds in
    # front of the screen and dives out of it.
    root, flames, lamp = make_rocket(); tilt = math.radians(ANGLE - 90); up, out_ = Vector((0, math.cos(math.radians(ANGLE)), math.sin(math.radians(ANGLE)))), Vector((0, -math.sin(math.radians(ANGLE)), math.cos(math.radians(ANGLE))))
    same = 290.5 * SCREEN_W / 1512 / 280 * 28; small, big = 0.86, 1.42
    drawn = Vector(screen_point(0.5, 575 / 982, ANGLE)) + up * 22 * same / 28
    def before(u, v, off): return Vector(screen_point(u, v, ANGLE)) + out_ * off
    begin, off_ = 19.75, 21.72
    rounds = [(off_, 0.5, 0.560, 3.2), (22.02, 0.49, 0.36, 3.3), (22.36, 0.33, 0.20, 3.5), (22.72, 0.13, 0.42, 3.8), (23.06, 0.27, 0.74, 3.8), (23.42, 0.60, 0.74, 3.5), (23.76, 0.87, 0.46, 3.6), (24.08, 0.74, 0.19, 4.4), (24.36, 0.55, 0.30, 7.5)]
    path = [(t, *before(u, v, off)) for t, u, v, off in rounds] + [(t + DROP - 14, *place) for t, *place in [(14.04, 0, -9.5, 13.6), (14.27, 0, -9.0, 20.5), (14.6, 0.5, -8, 38), (15.0, 3, -6, 78), (15.4, 9, 0, 122), (15.8, 10, 14, 158), (16.15, -6, 22, 180), (16.5, -14, 2, 186), (16.8, -7, -26, 181), (17.05, 3, -52, 177), (17.3, 13, -84, 172)]]
    over = path[-1][0]
    rest = before(0.5, 0.560, 3.2)
    root.rotation_mode = "QUATERNION"
    def pose(t):
        if t < off_:
            come = out_cubic(min(1, max(0, (t - begin) / 0.6))); size = same + (small - same) * (come + 0.22 * math.sin(math.pi * come))
            place = (drawn + out_ * -1.2).lerp(rest, come) + up * 0.16 * math.sin((t - begin) * 4.2) * come
            tremble = max(0, min(1, (t - 21.3) / 0.4)) ** 2 * 0.07
            place += Vector((dice.uniform(-1, 1), dice.uniform(-1, 1), dice.uniform(-1, 1))) * tremble
            # One whole turn, so everybody sees that it's round.
            spin = math.tau * ease(min(1, max(0, (t - begin - 0.12) / 1.35)))
            return place, mathutils.Euler((tilt, 0, 0)).to_quaternion() @ mathutils.Euler((0, 0, spin)).to_quaternion(), size
        place = Vector(spline(path, t)); ahead = Vector(spline(path, min(over, t + 0.04))) - Vector(spline(path, max(off_, t - 0.04)))
        turn = ahead.normalized().to_track_quat("Z", "Y") @ mathutils.Euler((0, 0, math.radians(180) + (t - off_) * 1.6)).to_quaternion()
        straight = mathutils.Euler((tilt, 0, 0)).to_quaternion()
        return place, straight.slerp(turn, ease(min(1, (t - off_) / 0.35))), small + (big - small) * ease(min(1, max(0, (t - (DROP - 0.35)) / 0.6)))
    for f in range(1, last + 1):
        t = (f - 1) / 30; hidden = t < begin or t > over + 0.1
        if hidden and f not in (1, at(begin) - 1, at(over + 0.1) + 2): continue
        place, turn, size = pose(min(max(t, begin), over)); root.location, root.rotation_quaternion = place, turn; root.scale = (0, 0, 0) if hidden else (size,) * 3
        for name in ("location", "rotation_quaternion", "scale"): root.keyframe_insert(name, frame=f)
    lamp.specular_factor = 0.0  # no round spot on the glass
    burn(flames, lamp, at(21.5), at(over + 0.1), 1500)

    # Smoke: it billows over the keys, then marks the way up.
    white = ball("smoke", cotton("smoke", "#F2B49A", "#FFFDF8", 1.0)); sky = ball("trail", cotton("trail", "#C9D8FF", "#FFFFFF", 1.0))
    def puff(mesh, f, start, end, size, stay):
        ob = bpy.data.objects.new("puff", mesh); scene.collection.objects.link(ob); ob.visible_shadow = False
        for k, (place, r) in ((f - 1, (start, 0)), (f + 5, (start.lerp(end, 0.55), size * 0.72)), (f + 14, (start.lerp(end, 0.9), size)), (f + stay, (end, 0))):
            ob.location = place; ob.scale = (r, r, r * 0.92); ob.keyframe_insert("location", frame=k); ob.keyframe_insert("scale", frame=k)
    # Small ones on its rounds, close together, so the way it flew stays on the picture for a moment.
    t = off_
    while t < DROP - 0.3:
        place, turn, size = pose(t); spot = place + turn @ Vector((0, 0, -4.4 * size)); step = (Vector(spline(path, t + 0.01)) - Vector(spline(path, max(off_, t - 0.01)))).length / 0.02
        for _ in range(2):
            here = spot + Vector([dice.uniform(-0.16, 0.16) for _ in range(3)])
            puff(white, at(t), here, here + Vector([dice.uniform(-0.55, 0.55) for _ in range(3)]) + out_ * 0.3, dice.uniform(0.24, 0.62), dice.randint(18, 34))
        t += min(1 / 60, 0.34 / max(step, 1))
    late = DROP - 14
    for f in range(at(13.75 + late), at(14.5 + late)):
        strong = min(1, 0.35 + (f - at(13.75 + late)) / 14)
        for _ in range(2 if strong < 0.4 else 5 if f < at(13.95 + late) else 12):
            a, far = dice.uniform(0, math.tau), dice.uniform(3, 17) * (0.45 + 0.85 * strong)
            start = Vector((dice.uniform(-1, 1), -8.5 + dice.uniform(-1, 1), 2.4)); end = start + Vector((math.cos(a) * far * 1.5, math.sin(a) * far * 0.8, dice.uniform(0.0, 1.0) ** 2 * 6.5 * strong))
            if end.y > 6: end.y = 6 - dice.uniform(0, 3)
            puff(white, f, start, end, dice.uniform(0.7, 1.9) * (0.5 + 0.6 * strong), dice.randint(24, 44))
    # As dense where it's fast as where it's slow: one every so many centimetres.
    t = 14.05 + late
    while t < 16.95 + late:
        place, turn, size = pose(t); spot = place + turn @ Vector((0, 0, -4.6 * size)); step = (Vector(spline(path, t + 0.01)) - Vector(spline(path, t - 0.01))).length / 0.02
        if spot.y > -34:
            for _ in range(2): puff(sky, at(t), spot + Vector([dice.uniform(-0.5, 0.5) for _ in range(3)]), spot + Vector([dice.uniform(-1.7, 1.7) for _ in range(3)]), dice.uniform(0.9, 1.9), dice.randint(26, 46))
        t += min(1 / 30, 1.5 / max(step, 1))

    # A sky of clouds above the desk, out of sight until the camera gets there.
    cloud = ball("cloud", cotton("cloud", "#BFD0FF", "#FFFFFF", 1.0), 3)
    spots = [(-34, 34, 62, 7), (38, 46, 74, 8), (-22, 52, 96, 9), (30, 20, 104, 6), (-46, 30, 122, 10), (52, 58, 136, 11), (-30, 16, 150, 6), (24, 62, 156, 9), (-62, 60, 176, 13), (60, 40, 168, 11), (-46, 74, 209, 12), (58, 84, 212, 13), (0, 95, 158, 14), (70, 70, 186, 12), (-72, 44, 150, 10)]
    for x, y, z, r in spots:
        # Balls melted into one soft shape.
        verts, faces = [], []
        for k in range(9):
            side = (k - 4) / 4; size = r * (1.0 - 0.60 * abs(side)) * dice.uniform(0.8, 1.12); spot = (side * r * 1.8, dice.uniform(-0.3, 0.3) * r, dice.uniform(0, 0.30) * r - 0.2 * r * abs(side)); first = len(verts)
            verts += [(v.co.x * size + spot[0], v.co.y * size * 0.85 + spot[1], v.co.z * size * 0.76 + spot[2]) for v in cloud.vertices]; faces += [tuple(first + i for i in p.vertices) for p in cloud.polygons]
        mesh = bpy.data.meshes.new("cloud"); mesh.from_pydata(verts, [], faces); mesh.materials.append(cloud.materials[0]); ob = bpy.data.objects.new("cloud", mesh); scene.collection.objects.link(ob); ob.location = (x, y, z); ob.visible_shadow = False
        melt = ob.modifiers.new("Melt", "REMESH"); melt.mode = "VOXEL"; melt.voxel_size = r * 0.055; melt.use_smooth_shade = True
        soft = ob.modifiers.new("Soft", "SMOOTH"); soft.factor = 0.9; soft.iterations = 14
    # Up there the lamps of the desk are far away, so the rocket brings its own sun.
    suns = [light("sun1", 30, 0, (-30, -40, 34), (0, 0, 0), (1.0, 0.97, 0.92)), light("sun2", 26, 0, (34, -14, -6), (0, 0, 0), (0.62, 0.76, 1.0))]
    follow = bpy.data.objects.new("follow", None); scene.collection.objects.link(follow)
    for sun, power in zip(suns, (42000, 16000)):
        sun.parent = follow
        for f, v in ((1, 0), (at(14.3 + late), 0), (at(14.9 + late), power)): sun.data.energy = v; sun.data.keyframe_insert("energy", frame=f)
    for f in range(at(DROP), at(over + 0.1)): follow.location = spline(path, (f - 1) / 30); follow.keyframe_insert("location", frame=f)

    # The camera: close enough to read, back when it gets bigger, low for the start, and up with it.
    s = lambda u, v: screen_point(u, v, ANGLE)
    way = [(0, 0, -64, 24, 0, 6, 8.8, 44), (1.4, 0, -57, 21.5, 0, 7, 10.6, 45), (2.6, -1.0, -33.5, 16.0, *s(0.5, 0.545), 46), (6.8, 1.2, -30.5, 15.6, *s(0.505, 0.56), 46), (8.3, 1.4, -31.5, 15.8, *s(0.505, 0.555), 46),
           # The three agents, then the one that asks.
           (9.7, 0.3, -36.5, 16.8, *s(0.5, 0.52), 46), (11.9, -0.4, -35.5, 16.5, *s(0.5, 0.52), 46), (12.9, 1.2, -33.5, 16.2, *s(0.56, 0.52), 46), (14.7, 4.6, -26.0, 15.6, *s(0.735, 0.53), 46), (16.5, 4.8, -25.6, 15.6, *s(0.74, 0.53), 46),
           # The drawing, around it once it's a thing, and back for its rounds.
           (17.9, 0.8, -35, 16.6, *s(0.5, 0.57), 46), (19.6, -0.6, -35.5, 16.6, *s(0.5, 0.57), 46), (20.9, -6.2, -36.5, 16.4, *s(0.5, 0.55), 46), (21.9, -6.6, -41, 16.0, *s(0.5, 0.53), 45), (23.3, -4.5, -42.5, 15.4, *s(0.5, 0.53), 44)]
    way += [(t + late, *rest_) for t, *rest_ in [(13.8, -6.5, -50, 12.8, 0, -2, 13.0, 42), (14.2, -7.4, -51, 13.0, 0, -7, 16.5, 40), (14.65, -6, -51, 24, 0.4, -7, 38, 38), (15.1, -3, -55, 70, 4, -4, 86, 36), (15.8, 0, -59, 136, 7, 12, 156, 36), (16.5, 0, -61, 172, -8, 4, 184, 36), (17.2, 0, -62, 177, 0, 0, 180, 36)]] + [(last / 30, 0, -68, 179, 0, 0, 183, 36)]
    for f in range(1, last + 1):
        t = (f - 1) / 30; x, y, z, a, b, c, lens = spline(way, t); jolt = 0.0 if t < DROP - 0.1 else 0.34 * math.exp(-(t - DROP + 0.1) * 2.4)
        shake = Vector((dice.uniform(-1, 1), 0, dice.uniform(-1, 1))) * jolt; look(Vector((a, b, c)) + shake, (x, y, z), f, lens)
    for thing in (camera, camera.data, root, follow):
        for c in thing.animation_data.action.fcurves:
            for k in c.keyframe_points: k.interpolation = "LINEAR"
    return last
