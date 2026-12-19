"""Renders an exported .glb in Blender in exactly the frame tests/model_sheet.gd uses, so the two compare 1:1.

Mirrors `model_sheet.tscn -- names=<asset> headings=1 pitch=<p> ground=<0|1>`: eight headings in one row per asset,
3.2 m apart, the same orthographic camera, sun, ambient light, background and linear tone mapping, 1600x900.
Both sides load the same .glb, so a difference means the export or a material translates badly (see
docs/art-direction/mockup-flow.md, step 5).

Run through the compute wrapper (fast lane):
  powershell -NoProfile -File tools/local-compute.ps1 -Label "#N blender views" -Exe blender -ArgList
    "-b -P tools/blender/view_sheet.py -- --glb assets/models/buildings/silo.glb --out tmp_silo_blender_p48.png --pitch 48 --ground 0"
Then: python tools/blender/compare_views.py tmp_silo_godot_p48.png tmp_silo_blender_p48.png --grid 8x1
"""
import argparse
import math
import os
import sys

import bpy
from mathutils import Vector

# Keep these in step with tests/model_sheet.gd (SPACING, HEADINGS, PITCH, the camera and _build_environment).
SPACING = 3.2  # metres between models
HEADINGS = 8
PITCH = 48.0  # degrees below the horizon, the game camera
CAM_TARGET_HEIGHT = 0.5  # metres: model_sheet aims at (0, 0.5, 0)
CAM_DISTANCE = 40.0
WIDTH, HEIGHT = 1600, 900
SUN_ROTATION_DEG = (-52.0, -135.0, 0.0)  # Godot rotation_degrees (X, Y, Z), applied in Godot's YXZ order
SUN_COLOR = (1.0, 0.95, 0.85)  # sRGB, as Godot's light_color
SUN_ENERGY = 1.1
BACKGROUND = (0.45, 0.62, 0.72)  # sRGB
AMBIENT = (0.58, 0.72, 0.85)  # sRGB, ambient_light_energy 1.0
# Studio light (--light studio) for step 4 against a mockup: the brief asks Nano Banana for a plain light-grey
# background and soft neutral light, so a neutral render keeps the house colours comparable. Not a game look.
STUDIO_BACKGROUND = (0.85, 0.85, 0.85)  # sRGB
STUDIO_AMBIENT = (0.75, 0.75, 0.75)  # sRGB
GROUND = (0.34, 0.5, 0.3)  # sRGB albedo, roughness 1
GROUND_SIZE = 60.0
SAMPLES = 32  # flat colours denoise cleanly at this count
SUN_ANGLE_DEG = 0.5  # a near-hard shadow edge, like Godot's default directional shadow


def _lin(c):
	# sRGB -> linear, the same formula as building_models._lin; Godot converts its sRGB colours the same way.
	return tuple(((v + 0.055) / 1.055) ** 2.4 if v > 0.04045 else v / 12.92 for v in c)


def _godot_to_blender(v):
	# The glTF importer maps Godot/glTF (x, y-up, z-toward-camera) to Blender (x, -z, z-up).
	return Vector((v[0], -v[2], v[1]))


def _sun_direction():
	# Godot lights shine along their local -Z. Basis from YXZ Euler angles: R = Ry * Rx * Rz (Rz is 0 here).
	rx, ry = (math.radians(a) for a in SUN_ROTATION_DEG[:2])
	d = (0.0, math.sin(rx), -math.cos(rx))  # Rx applied to (0, 0, -1)
	d = (math.sin(ry) * d[2], d[1], math.cos(ry) * d[2])  # then Ry
	return _godot_to_blender(d)


def _parse_args():
	argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
	p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
	p.add_argument("--glb", required=True, help="one .glb or several, comma-separated (one row each)")
	p.add_argument("--out", required=True)
	p.add_argument("--pitch", type=float, default=PITCH, help="0 = elevations, 48 = game camera, 90 = top")
	p.add_argument("--ground", type=int, default=1, help="0 hides the ground, as model_sheet's ground=0")
	p.add_argument("--zoom", type=float, default=1.0)
	p.add_argument("--light", choices=("game", "studio"), default="game",
		help="game = model_sheet lighting (step 5); studio = neutral light-grey, to compare with a mockup (step 4)")
	return p.parse_args(argv)


def _import_glb(path):
	before = set(bpy.data.objects)
	bpy.ops.import_scene.gltf(filepath=os.path.abspath(path))
	new = [o for o in bpy.data.objects if o not in before]
	holder = bpy.data.objects.new("holder", None)
	bpy.context.scene.collection.objects.link(holder)
	for o in new:
		if o.parent is None:
			o.parent = holder
	_vertex_colours_multiply(new)
	return holder


def _vertex_colours_multiply(objects):
	# glTF says COLOR_0 multiplies the base colour, and Godot (import_mineral.gd) does so; Blender's importer
	# may leave the attribute unconnected, which would make faceted minerals look grey here only.
	for o in objects:
		if o.type != "MESH" or not o.data.color_attributes:
			continue
		attr = o.data.color_attributes[0].name
		for slot in o.material_slots:
			m = slot.material
			if m is None or not m.use_nodes:
				continue
			bsdf = next((n for n in m.node_tree.nodes if n.type == "BSDF_PRINCIPLED"), None)
			if bsdf is None or bsdf.inputs["Base Color"].is_linked:
				continue
			nodes, links = m.node_tree.nodes, m.node_tree.links
			col = nodes.new("ShaderNodeVertexColor")
			col.layer_name = attr
			mix = nodes.new("ShaderNodeMix")
			mix.data_type = "RGBA"
			mix.blend_type = "MULTIPLY"
			mix.inputs["Factor"].default_value = 1.0
			mix.inputs[6].default_value = bsdf.inputs["Base Color"].default_value  # A: the material colour
			links.new(col.outputs["Color"], mix.inputs[7])  # B: the vertex colour
			links.new(mix.outputs[2], bsdf.inputs["Base Color"])


def _world(background, ambient_colour):
	world = bpy.data.worlds.new("sheet")
	world.use_nodes = True
	nodes, links = world.node_tree.nodes, world.node_tree.links
	nodes.clear()
	ambient = nodes.new("ShaderNodeBackground")
	ambient.inputs["Color"].default_value = (*_lin(ambient_colour), 1.0)
	visible = nodes.new("ShaderNodeBackground")
	visible.inputs["Color"].default_value = (*_lin(background), 1.0)
	path = nodes.new("ShaderNodeLightPath")
	sees_bg = nodes.new("ShaderNodeMath")
	sees_bg.operation = "MAXIMUM"
	mix = nodes.new("ShaderNodeMixShader")
	out = nodes.new("ShaderNodeOutputWorld")
	# Godot shows the background colour to the camera and in reflections (reflected_light_source BG) and lights
	# diffuse surfaces with the ambient colour. Without the glossy branch the ivory loses its blue sheen (calibration).
	links.new(path.outputs["Is Camera Ray"], sees_bg.inputs[0])
	links.new(path.outputs["Is Glossy Ray"], sees_bg.inputs[1])
	links.new(sees_bg.outputs["Value"], mix.inputs["Fac"])
	links.new(ambient.outputs["Background"], mix.inputs[1])
	links.new(visible.outputs["Background"], mix.inputs[2])
	links.new(mix.outputs["Shader"], out.inputs["Surface"])
	bpy.context.scene.world = world


def _sun():
	data = bpy.data.lights.new("sun", "SUN")
	data.color = _lin(SUN_COLOR)
	# Godot multiplies light energy by pi so a white Lambert surface facing the sun shows `energy`;
	# Cycles' sun strength is irradiance, which a Lambert surface divides by pi.
	data.energy = SUN_ENERGY * math.pi
	data.angle = math.radians(SUN_ANGLE_DEG)
	sun = bpy.data.objects.new("sun", data)
	sun.rotation_euler = _sun_direction().to_track_quat("-Z", "Y").to_euler()
	bpy.context.scene.collection.objects.link(sun)


def _ground():
	bpy.ops.mesh.primitive_plane_add(size=GROUND_SIZE)
	plane = bpy.context.active_object
	mat = bpy.data.materials.new("ground")
	mat.use_nodes = True
	bsdf = mat.node_tree.nodes["Principled BSDF"]
	bsdf.inputs["Base Color"].default_value = (*_lin(GROUND), 1.0)
	bsdf.inputs["Roughness"].default_value = 1.0
	plane.data.materials.append(mat)


def _camera(cols, rows, pitch, zoom):
	data = bpy.data.cameras.new("cam")
	data.type = "ORTHO"
	size = max(cols * SPACING * 9.0 / 16.0, rows * SPACING * 0.75 + 1.5) / zoom  # model_sheet's cam.size (height)
	data.ortho_scale = size * WIDTH / HEIGHT  # Blender's ortho scale spans the wider side
	data.clip_start, data.clip_end = 0.5, 200.0
	cam = bpy.data.objects.new("cam", data)
	p = math.radians(pitch)
	# Looking toward Blender +Y (Godot -Z), tilted down by the pitch; placed CAM_DISTANCE back from the target.
	cam.rotation_euler = (math.radians(90.0) - p, 0.0, 0.0)
	cam.location = (0.0, -CAM_DISTANCE * math.cos(p), CAM_TARGET_HEIGHT + CAM_DISTANCE * math.sin(p))
	bpy.context.scene.collection.objects.link(cam)
	bpy.context.scene.camera = cam


def _render_settings(out):
	scene = bpy.context.scene
	scene.render.engine = "CYCLES"
	scene.cycles.device = "CPU"
	scene.cycles.samples = SAMPLES
	scene.cycles.use_denoising = True
	scene.render.resolution_x, scene.render.resolution_y = WIDTH, HEIGHT
	scene.render.resolution_percentage = 100
	scene.view_settings.view_transform = "Standard"  # Godot's TONE_MAPPER_LINEAR: no filmic curve
	scene.view_settings.look = "None"
	scene.view_settings.exposure = 0.0
	scene.render.image_settings.file_format = "PNG"
	scene.render.filepath = os.path.abspath(out)


def main():
	args = _parse_args()
	bpy.ops.wm.read_factory_settings(use_empty=True)
	paths = args.glb.split(",")
	rows = len(paths)
	for r, path in enumerate(paths):
		for h in range(HEADINGS):
			holder = _import_glb(path)
			holder.location = _godot_to_blender(((h - (HEADINGS - 1) / 2.0) * SPACING, 0.0, (r - (rows - 1) / 2.0) * SPACING))
			holder.rotation_euler = (0.0, 0.0, math.tau * h / HEADINGS)  # Godot rotation.y maps to Blender Z
	if args.light == "studio":
		_world(STUDIO_BACKGROUND, STUDIO_AMBIENT)
	else:
		_world(BACKGROUND, AMBIENT)
	_sun()
	if args.ground:
		_ground()
	_camera(HEADINGS, rows, args.pitch, args.zoom)
	_render_settings(args.out)
	bpy.ops.render.render(write_still=True)
	print("view sheet written: %s" % args.out)


main()
