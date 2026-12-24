# The shots of the film. Run by macbook.py, which has everything used here. 30 pictures a second.

def studio(dark=True):
    ground((0.010, 0.013, 0.026), 0.32)
    world.node_tree.nodes["Background"].inputs[0].default_value = (0.010, 0.016, 0.040, 1); world.node_tree.nodes["Background"].inputs[1].default_value = 1.0
    # A long soft box behind for the edge of the metal, one above, and a cool one from the left.
    light("back", 60, 26000, (6, 62, 46), (0, 8, 4), (0.80, 0.88, 1.0), 10)
    light("top", 46, 15000, (-10, -8, 62), (0, 0, 0), (0.92, 0.95, 1.0), 30)
    light("side", 12, 9000, (-58, -14, 20), (0, 0, 3), (0.45, 0.62, 1.0), 40)


def test():
    studio(); set_lid(72); show("test")
    look((0, 4, 9), (0, -62, 24), 1, 42)
    look((9.5, -1.0, 1.0), (13.5, -17, 11), 2, 50)
    look((0, 6, 9), (-34, -48, 20), 3, 45)
    look(screen_point(0.5, 0.42, 72), (3, -30, 14), 4, 40)
    for c in camera.animation_data.action.fcurves:
        for k in c.keyframe_points: k.interpolation = "CONSTANT"
    return 4


with open(os.path.join(HERE, "..", "src", "shots.json")) as file: LENGTHS = {k: v["length"] + 8 for k, v in __import__("json").load(file).items()}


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
        for f, v in ((1, 0.0), (down - 2, 0.0), (down + 3, 3.2), (58, 3.2), (LENGTHS["keys"], 2.0)): node.default_value = v; node.keyframe_insert("default_value", frame=f)
        node_color = glow.node_tree.nodes["Principled BSDF"].inputs["Base Color"]
        for f, v in ((1, (0.75, 0.77, 0.8, 1)), (down, (0.75, 0.77, 0.8, 1)), (down + 3, (0.24, 0.48, 1, 1))): node_color.default_value = v; node_color.keyframe_insert("default_value", frame=f)
    return LENGTHS["keys"]

def dinner():
    studio(); set_lid(ANGLE); show("dinner")
    end = LENGTHS["dinner"]
    travel((1, (0, 5, 8.6), (0, -66, 25), 44), (70, (0, 7, 11.0), (0, -56, 21), 46), (150, screen_point(0.5, 0.50, ANGLE), (-1.5, -38, 17), 46), (end, screen_point(0.505, 0.47, ANGLE), (2.0, -35, 16.5), 47))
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
    travel((1, screen_point(0.42, 0.52, ANGLE), (-4, -36, 16), 46), (120, screen_point(0.42, 0.52, ANGLE), (-3, -33, 16), 46), (end, (0, 7, 10.4), (5, -56, 21), 46))
    return end

def shortcut():
    studio(); set_lid(ANGLE); show("shortcut"); end = LENGTHS["shortcut"]
    travel((1, screen_point(0.52, 0.48, ANGLE), (7, -30, 16), 46), (end, screen_point(0.54, 0.47, ANGLE), (5, -21, 15.4), 47))
    return end

def end():
    studio(); show("rocket", still=True); last = LENGTHS["end"]
    travel((1, (0, 5, 8.6), (0, -60, 24), 44), (last, (0, 5, 7.0), (0, -74, 27), 44))
    set_lid(ANGLE, 1); set_lid(ANGLE, 8); set_lid(179.6, 58)
    # The picture goes out as it closes.
    s = emit.inputs["Strength"]
    for f, v in ((1, 1.0), (24, 1.0), (46, 0.0)): s.default_value = v; s.keyframe_insert("default_value", frame=f)
    return last

SHOTS = {"test": test, "keys": keys_shot, "dinner": dinner, "close": close, "export": export, "maths": maths, "rocket": rocket, "shortcut": shortcut, "end": end}
