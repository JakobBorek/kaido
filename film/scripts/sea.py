"""Pictures for the made-up holiday film in the film editor: the open sea at different times of day.

  Blender -b -P film/scripts/sea.py -- OUT_DIR NAME… [--width 1600]
"""
import math, os, sys
import bpy
from mathutils import Vector

args = sys.argv[sys.argv.index("--") + 1:]
out = args[0]; width = int(args[args.index("--width") + 1]) if "--width" in args else 1600
names = [a for a in args[1:] if not a.startswith("--") and not a.isdigit()]

# name: sun height and direction in degrees, sun size, camera height, look up/down, lens, wave height, wind, exposure, seed
VIEWS = {
    "sunset": (3.2, 5, 1.6, 1.9, 0.5, 34, 0.9, 11, -4.1, 3),
    "swell": (11, -16, 1.0, 2.6, -1.0, 38, 1.8, 17, -5.2, 8),
    "morning": (34, 158, 0.6, 3.0, 1.0, 30, 0.8, 10, -4.0, 5),
    "dusk": (-1.2, -12, 1.0, 2.4, 2.5, 26, 0.5, 8, 1.45, 12),
    "glitter": (7, 2, 1.0, 5.5, -4.5, 62, 0.8, 10, -5.2, 21),
}

for name in names:
    sun, turn, size, height, tilt, lens, waves, wind, exposure, seed = VIEWS[name]
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    world = bpy.data.worlds.new("sky"); scene.world = world; world.use_nodes = True
    nodes, links = world.node_tree.nodes, world.node_tree.links
    sky = nodes.new("ShaderNodeTexSky"); sky.sky_type = "NISHITA"
    sky.sun_elevation = math.radians(sun); sky.sun_rotation = math.radians(turn); sky.sun_size = math.radians(size)
    sky.sun_intensity = 0.6; sky.air_density = 1.4; sky.dust_density = 2.2; sky.ozone_density = 1.6
    # Thin clouds, stretched along the horizon.
    coord = nodes.new("ShaderNodeTexCoord"); mapping = nodes.new("ShaderNodeMapping"); mapping.inputs["Scale"].default_value = (1.6, 1.6, 9); mapping.inputs["Location"].default_value = (seed, 0, 0)
    noise = nodes.new("ShaderNodeTexNoise"); noise.inputs["Scale"].default_value = 2.2; noise.inputs["Detail"].default_value = 9; noise.inputs["Roughness"].default_value = 0.62
    ramp = nodes.new("ShaderNodeValToRGB"); ramp.color_ramp.elements[0].position = 0.50; ramp.color_ramp.elements[1].position = 0.78
    # A cloud is the sky's own light once more, a little warmer. Never brighter than that, or the colours turn.
    more = nodes.new("ShaderNodeVectorMath"); more.operation = "MULTIPLY"; more.inputs[1].default_value = (1.35, 1.22, 1.16)
    cloud = nodes.new("ShaderNodeMix"); cloud.data_type = "RGBA"
    dim = nodes.new("ShaderNodeMath"); dim.operation = "MULTIPLY"; dim.inputs[1].default_value = 0.85
    links.new(coord.outputs["Generated"], mapping.inputs["Vector"]); links.new(mapping.outputs["Vector"], noise.inputs["Vector"]); links.new(noise.outputs["Fac"], ramp.inputs["Fac"])
    links.new(ramp.outputs["Color"], dim.inputs[0]); links.new(dim.outputs[0], cloud.inputs["Factor"]); links.new(sky.outputs["Color"], more.inputs[0])
    links.new(sky.outputs["Color"], cloud.inputs[6]); links.new(more.outputs[0], cloud.inputs[7])
    background = nodes["Background"]; background.inputs["Strength"].default_value = 1.0
    links.new(cloud.outputs[2], background.inputs["Color"])

    mesh = bpy.data.meshes.new("sea"); sea = bpy.data.objects.new("sea", mesh); scene.collection.objects.link(sea)
    # The tiles are added to the right and to the back, so this puts them around the middle.
    sea.location = (-300, -300, 0)
    ocean = sea.modifiers.new("Ocean", "OCEAN"); ocean.geometry_mode = "GENERATE"
    ocean.repeat_x = ocean.repeat_y = 11; ocean.resolution = ocean.viewport_resolution = 17; ocean.spatial_size = 60
    ocean.wave_scale = waves; ocean.choppiness = 1.15; ocean.wind_velocity = wind; ocean.wave_scale_min = 0.02; ocean.random_seed = seed; ocean.time = seed * 1.7
    ocean.use_normals = False
    water = bpy.data.materials.new("water"); water.use_nodes = True; b = water.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (0.004, 0.030, 0.046, 1) if name != "morning" else (0.003, 0.055, 0.085, 1)
    b.inputs["Roughness"].default_value = 0.07; b.inputs["IOR"].default_value = 1.333
    ripple = water.node_tree.nodes.new("ShaderNodeTexNoise"); ripple.inputs["Scale"].default_value = 2.6; ripple.inputs["Detail"].default_value = 8
    where = water.node_tree.nodes.new("ShaderNodeTexCoord"); bump = water.node_tree.nodes.new("ShaderNodeBump"); bump.inputs["Strength"].default_value = 0.22; bump.inputs["Distance"].default_value = 0.10
    water.node_tree.links.new(where.outputs["Object"], ripple.inputs["Vector"]); water.node_tree.links.new(ripple.outputs["Fac"], bump.inputs["Height"]); water.node_tree.links.new(bump.outputs["Normal"], b.inputs["Normal"])
    mesh.materials.append(water)
    # Beyond the waves the sea goes on flat, to the horizon.
    edge, far = 11 * 60 / 2 - 6, 40000
    ring = bpy.data.meshes.new("ring"); corners = [(-1, -1), (1, -1), (1, 1), (-1, 1)]
    ring.from_pydata([(x * k, y * k, 0) for k in (edge, far) for x, y in corners], [], [(i, (i + 1) % 4, 4 + (i + 1) % 4, 4 + i) for i in range(4)]); ring.materials.append(water)
    scene.collection.objects.link(bpy.data.objects.new("ring", ring))

    camera = bpy.data.objects.new("camera", bpy.data.cameras.new("camera")); scene.collection.objects.link(camera); scene.camera = camera
    camera.location = (0, -300, height); camera.rotation_euler = (math.radians(90 + tilt), 0, 0); camera.data.lens = lens; camera.data.clip_end = 100000
    scene.render.engine = "CYCLES"; prefs = bpy.context.preferences.addons["cycles"].preferences
    prefs.compute_device_type = "METAL"; prefs.get_devices()
    for device in prefs.devices: device.use = True
    scene.cycles.device = "GPU"; scene.cycles.samples = 96; scene.cycles.use_denoising = True; scene.cycles.max_bounces = 5
    scene.view_settings.view_transform = "AgX"; scene.view_settings.look = "AgX - Medium High Contrast"; scene.view_settings.exposure = exposure
    scene.render.resolution_x, scene.render.resolution_y = width, width * 9 // 16
    scene.render.image_settings.file_format = "JPEG"; scene.render.image_settings.quality = 92
    scene.render.filepath = os.path.join(out, name + ".jpg"); bpy.ops.render.render(write_still=True)
