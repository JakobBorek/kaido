import json
with open(os.path.join(HERE, "..", "src", "shots.json")) as file: LENGTHS = {k: v["length"] + 8 for k, v in json.load(file).items()}
# The shots of the film. Run by macbook.py, which has everything used here. 30 pictures a second.

# Every scene has its own colours, as if the day went by: below, above, and a warm light in the upper right corner.
SKIES = json.load(open(os.path.join(HERE, "..", "src", "skies.json")))

def studio():
    sky = SKIES.get(SHOT, SKIES["dinner"]); last = LENGTHS.get(SHOT, 4)
    mild = tuple(0.55 + 0.45 * c / max(srgb(sky[1])) for c in srgb(sky[1]))
    room(sky, last, mild)
    # A long soft box behind for the edge of the metal, a big one above, and the warm light of the corner.
    light("back", 60, 24000, (6, 62, 46), (0, 8, 4), (0.95, 0.97, 1.0), 10)
    light("top", 60, 52000, (-12, -6, 70), (0, 0, 0), (1.0, 0.99, 0.97), 44)
    light("warm", 26, 12000, (58, 6, 30), (0, 2, 4), srgb(sky[2]), 40)


def rockettest():
    studio(); set_lid(ANGLE); show("rocket", still=True)
    root, flames, lamp = make_rocket(); root.location = (3, -4, 13); root.rotation_euler = (math.radians(8), math.radians(14), math.radians(-18)); burn(flames, lamp, 2, 20, 900)
    travel((1, (0, 0, 10), (0, -52, 18), 44), (20, (0, 0, 10), (0, -50, 18), 44)); return 20


def test():
    studio(); set_lid(72); show("test")
    look((0, 4, 9), (0, -62, 24), 1, 42)
    look((9.5, -1.0, 1.0), (13.5, -17, 11), 2, 50)
    look((0, 6, 9), (-34, -48, 20), 3, 45)
    look(screen_point(0.5, 0.42, 72), (3, -30, 14), 4, 40)
    for c in camera.animation_data.action.fcurves:
        for k in c.keyframe_points: k.interpolation = "CONSTANT"
    return 4




def travel(*stations):
    """Camera stations: (frame, looks at, stands at, lens). Soft at the ends, never still in between."""
    for frame, at, frm, lens in stations: look(at, frm, frame, lens)
    curves = list(camera.animation_data.action.fcurves) + list(camera.data.animation_data.action.fcurves)
    for c in curves:
        for k in c.keyframe_points: k.interpolation = "BEZIER"; k.handle_left_type = k.handle_right_type = "AUTO_CLAMPED"
    for c in curves:
        if len(c.keyframe_points) == 2:
            for k in c.keyframe_points: k.interpolation = "SINE"; k.easing = "EASE_IN_OUT"


def blur(f, distance_to):
    camera.data.dof.use_dof = True; camera.data.dof.aperture_fstop = f
    focus.location = distance_to; camera.data.dof.focus_object = focus


ANGLE = 74

def keys_shot():
    studio(); set_lid(ANGLE); show("dinner", 0.0)
    option, up = keys["option "], keys["up"]
    # Both keys in the right half, room for words on the left.
    middle = Vector(((option.location.x + up.location.x) / 2, option.location.y + 0.2, TOP))
    travel((1, middle + Vector((-1.7, 0.7, 0)), middle + Vector((-1.2, -14.0, 7.8)), 50), (LENGTHS["keys"], middle + Vector((-1.2, 0.6, 0)), middle + Vector((0.4, -12.0, 6.8)), 50))
    blur(1.4, middle)
    # The marks on the two keys light up with the press.
    for name, down in (("option ", 34), ("up", 40)):
        press(name, [(down, 54)])
        glow = GLOW.copy(); node = glow.node_tree.nodes["Principled BSDF"].inputs["Emission Strength"]
        for child in keys[name].children: child.data.materials.clear(); child.data.materials.append(glow)
        for f, v in ((1, 0.0), (down - 2, 0.0), (down + 3, 1.1), (60, 1.1), (LENGTHS["keys"], 1.0)): node.default_value = v; node.keyframe_insert("default_value", frame=f)
        node_color = glow.node_tree.nodes["Principled BSDF"].inputs["Base Color"]
        for f, v in ((1, (0.75, 0.77, 0.8, 1)), (down, (0.75, 0.77, 0.8, 1)), (down + 3, (0.01, 0.06, 0.5, 1))): node_color.default_value = v; node_color.keyframe_insert("default_value", frame=f)
    return LENGTHS["keys"]

def dinner():
    studio(); set_lid(ANGLE); show("dinner")
    end = LENGTHS["dinner"]
    travel((1, (0, 5, 8.6), (0, -66, 25), 44), (84, (0, 7, 11.0), (0, -57, 21), 46), (176, screen_point(0.5, 0.50, ANGLE), (-1.5, -38, 17), 46), (end, screen_point(0.505, 0.47, ANGLE), (2.0, -34.5, 16.5), 47))
    return end

def close():
    studio(); set_lid(ANGLE); show("close"); end = LENGTHS["close"]
    travel((1, (0.5, 7, 9.4), (-31, -45, 21), 45), (end, (0.5, 7, 9.6), (-24, -46, 20), 47))
    return end

def export():
    studio(); set_lid(ANGLE); show("export"); end = LENGTHS["export"]
    travel((1, screen_point(0.5, 0.4, ANGLE), (4, -40, 17), 46), (92, screen_point(0.56, 0.36, ANGLE), (9, -33, 16.5), 47), (end, screen_point(0.66, 0.30, ANGLE), (13, -21, 17), 48))
    return end

def maths():
    studio(); set_lid(ANGLE); show("maths"); end = LENGTHS["maths"]
    travel((1, screen_point(0.5, 0.44, ANGLE), (-9, -38, 17), 46), (end, screen_point(0.47, 0.44, ANGLE), (-6, -16.5, 15.4), 47))
    return end

def rocket():
    studio(); set_lid(ANGLE); show("rocket"); end = LENGTHS["rocket"]
    travel((1, screen_point(0.42, 0.52, ANGLE), (-4, -37, 16), 46), (146, screen_point(0.42, 0.52, ANGLE), (-3, -33, 16), 46), (end, (0, 7, 10.4), (5, -56, 21), 46))
    return end

def end():
    studio(); show("rocket", still=True); last = LENGTHS["end"]
    travel((1, (0, 5, 8.6), (0, -58, 23), 44), (last, (0, 5, 7.0), (0, -76, 28), 44))
    # It closes on the last chord.
    set_lid(ANGLE, 1); set_lid(ANGLE, 80); set_lid(179.6, 128)
    # The picture goes out as it closes.
    s = emit.inputs["Strength"]
    for f, v in ((1, 1.0), (96, 1.0), (116, 0.0)): s.default_value = v; s.keyframe_insert("default_value", frame=f)
    return last

SHOTS = {"test": test, "rockettest": rockettest, "keys": keys_shot, "dinner": dinner, "close": close, "export": export, "maths": maths, "rocket": rocket, "end": end}
