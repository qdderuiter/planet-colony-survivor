"""Original low-poly models for the buildings and the drone, built from bevelled primitives (bpy, headless).

Used by export_glb.py. Footprint is about one grid cell (1.47 m); Blender Z is up and the front of every
model faces -Y, which becomes +Z (toward the camera) in the glb. Part names carry hints for the game:
- `anim_*`  node the game rotates or moves (drill bit, fan, rotors, solar tracker).
- `lamp_*`  empty where the game puts an OmniLight3D.
- `emit_*`  material that glows; the game raises its emission at night or when the machine runs.
"""
import bpy
import math

# Shared finishes in linear RGB, roughness, metallic and optional emission strength.
# Keep the lighter solar grid separate so its thin dividers survive foreshortening.
IVORY = ((0.65, 0.585, 0.455), 0.66, 0.04)
ORANGE = ((0.90, 0.175, 0.022), 0.48, 0.08)
CHARCOAL = ((0.065, 0.083, 0.105), 0.62, 0.18)
BRUSHED = ((0.35, 0.395, 0.43), 0.62, 0.46)
CYAN = ((0.036, 0.455, 0.59), 0.40, 0.0, 0.55)

# Special-purpose materials use sRGB.
RUBBER = (0.18, 0.19, 0.20)
WOOD = (0.62, 0.45, 0.28)
GLASS = (0.30, 0.68, 0.82)
AMBER = (0.95, 0.66, 0.20)


def _lin(c):
	return tuple(((v + 0.055) / 1.055) ** 2.4 if v > 0.04045 else v / 12.92 for v in c)


class Kit:
	"""Collects the objects of one model and creates materials on demand."""

	def __init__(self):
		bpy.ops.wm.read_factory_settings(use_empty=True)
		self.objs = []
		self._mats = {}

	def mat(self, name, col, rough=0.5, metal=0.0, emit=0.0, alpha=1.0, linear=False):
		"""`col` is sRGB; with linear=True it is linear RGB and goes into the shader as it is."""
		key = (name, col, rough, metal, emit, alpha, linear)
		if key in self._mats:
			return self._mats[key]
		rgb = col if linear else _lin(col)
		m = bpy.data.materials.new(name)
		m.use_nodes = True
		b = m.node_tree.nodes["Principled BSDF"]
		b.inputs["Base Color"].default_value = (*rgb, 1.0)
		b.inputs["Roughness"].default_value = rough
		b.inputs["Metallic"].default_value = metal
		if emit:
			b.inputs["Emission Color"].default_value = (*rgb, 1.0)
			b.inputs["Emission Strength"].default_value = emit
		if alpha < 1.0:
			b.inputs["Alpha"].default_value = alpha
		self._mats[key] = m
		return m

	def finish(self, name, preset):
		"""Share surface response while retaining each part's material hook."""
		return self.mat(name, *preset, linear=True)

	def _finish(self, mat, name, bevel, parent, smooth=True):
		o = bpy.context.active_object
		o.name = name
		o.data.materials.append(mat)
		if bevel:
			md = o.modifiers.new("bevel", "BEVEL")
			# Widen the highlight on housings, but leave a flat face on narrow rails.
			short_side = min(o.dimensions)
			md.width = min(bevel * 1.6, short_side * 0.32)
			md.segments = 3 if md.width >= 0.025 else 2
			md.limit_method = "ANGLE"
		if smooth:
			bpy.ops.object.shade_smooth()
		if parent is not None:
			o.parent = parent
		self.objs.append(o)
		return o

	def box(self, name, size, loc, mat, rot=(0, 0, 0), bevel=0.02, parent=None):
		bpy.ops.mesh.primitive_cube_add(size=1.0, location=loc, rotation=rot)
		bpy.context.active_object.scale = size
		bpy.ops.object.transform_apply(scale=True)
		return self._finish(mat, name, bevel, parent, smooth=False)

	def cyl(self, name, r, depth, loc, mat, rot=(0, 0, 0), seg=32, r2=None, bevel=0.015, parent=None):
		if r2 is None:
			bpy.ops.mesh.primitive_cylinder_add(radius=r, depth=depth, location=loc, rotation=rot, vertices=seg)
		else:
			bpy.ops.mesh.primitive_cone_add(radius1=r, radius2=r2, depth=depth, location=loc, rotation=rot, vertices=seg)
		return self._finish(mat, name, bevel, parent)

	def sphere(self, name, r, loc, mat, scale=(1, 1, 1), parent=None, seg=32):
		bpy.ops.mesh.primitive_uv_sphere_add(radius=r, location=loc, segments=seg, ring_count=seg // 2)
		bpy.context.active_object.scale = scale
		bpy.ops.object.transform_apply(scale=True)
		return self._finish(mat, name, 0.0, parent)

	def dome(self, name, r, loc, mat, height_scale=1.0, parent=None, seg=40):
		"""Upper half of a sphere (open at the bottom), r wide and r * height_scale tall."""
		import bmesh
		bpy.ops.mesh.primitive_uv_sphere_add(radius=r, location=loc, segments=seg, ring_count=seg // 2)
		o = bpy.context.active_object
		bm = bmesh.new()
		bm.from_mesh(o.data)
		bmesh.ops.delete(bm, geom=[v for v in bm.verts if v.co.z < -1e-4], context="VERTS")
		bm.to_mesh(o.data)
		bm.free()
		o.scale = (1, 1, height_scale)
		bpy.ops.object.transform_apply(scale=True)
		return self._finish(mat, name, 0.0, parent)

	def beam(self, name, p0, p1, thick, mat, parent=None):
		"""A round strut from point p0 to p1."""
		import mathutils
		a, b = mathutils.Vector(p0), mathutils.Vector(p1)
		d = b - a
		rot = mathutils.Vector((0, 0, 1)).rotation_difference(d.normalized()).to_euler()
		return self.cyl(name, thick, d.length, tuple((a + b) / 2), mat, rot=tuple(rot), seg=10, bevel=0.0, parent=parent)

	def torus(self, name, major, minor, loc, mat, rot=(0, 0, 0), parent=None):
		bpy.ops.mesh.primitive_torus_add(major_radius=major, minor_radius=minor, location=loc, rotation=rot,
			major_segments=40, minor_segments=12)
		return self._finish(mat, name, 0.0, parent)

	def empty(self, name, loc, parent=None):
		o = bpy.data.objects.new(name, None)
		bpy.context.scene.collection.objects.link(o)
		o.location = loc
		if parent is not None:
			o.parent = parent
		self.objs.append(o)
		return o


def _plinth(k, w, d, h=0.08):
	return k.box("plinth", (w, d, h), (0, 0, h / 2), k.finish("plinth", CHARCOAL), bevel=0.02)


def _batch(k, anchor, *details):
	"""Keep the original node and pivot, baking each bevel before joining the static details."""
	bpy.ops.object.select_all(action="DESELECT")
	for part in (anchor, *details):
		part.select_set(True)
		bpy.context.view_layer.objects.active = part
		for modifier in list(part.modifiers):
			bpy.ops.object.modifier_apply(modifier=modifier.name)
	for part in details:
		k.objs.remove(part)
	bpy.context.view_layer.objects.active = anchor
	bpy.ops.object.join()


def _crate(k):
	body = k.finish("crate_panel", ORANGE)
	strap = k.finish("crate_strap", CHARCOAL)
	trim = k.finish("crate_trim", CHARCOAL)
	k.box("body", (1.07, 1.07, 0.53), (0, 0, 0.37), body, bevel=0.055)
	k.box("lid", (1.1, 1.1, 0.31), (0, 0, 0.76), k.finish("crate_lid", IVORY), bevel=0.06)
	for sx in (-1, 1):
		for sy in (-1, 1):
			k.box("post", (0.18, 0.18, 0.15), (sx * 0.45, sy * 0.45, 0.105), trim)
	for x in (-0.31, 0.31):
		k.box("lid_strap", (0.115, 1.14, 0.055), (x, 0, 0.92), strap, bevel=0.012)
		for y in (-0.55, 0.55):
			k.box("side_strap", (0.115, 0.05, 0.82), (x, y, 0.51), strap, bevel=0.012)
	k.box("label", (0.37, 0.054, 0.19), (0, -0.55, 0.39), trim)
	k.box("handle", (0.25, 0.05, 0.065), (0, -0.59, 0.39), k.finish("crate_label", ORANGE), bevel=0.01)
	for x in (-0.28, 0.28):
		k.box("skid", (0.56, 1.13, 0.14), (x, 0, 0.07), trim, bevel=0.018)


def _smelter(k):
	body = k.finish("smelter_shell", IVORY)
	band = k.finish("smelter_band", ORANGE)
	graphite = k.finish("smelter_graphite", CHARCOAL)
	dark = k.finish("smelter_dark", CHARCOAL)
	glow = k.mat("emit_furnace", (1.0, 0.45, 0.12), 0.4, emit=3.0)
	k.box("skid", (0.86, 1.04, 0.14), (-0.27, 0, 0.07), graphite)
	k.box("skid", (0.54, 1.04, 0.14), (0.43, 0, 0.07), graphite)
	k.box("furnace", (0.81, 0.96, 0.79), (-0.27, 0, 0.51), body, bevel=0.045)
	k.box("furnace_cap", (0.84, 0.99, 0.15), (-0.27, 0, 0.93), band, bevel=0.03)
	vents = [k.box("vent", (0.035, 0.27, 0.02), (x, 0, 1.01), graphite, bevel=0)
		for x in (-0.47, -0.39, -0.31, -0.23, -0.15)]
	_batch(k, k.box("mouth_frame", (0.72, 0.13, 0.53), (-0.27, -0.49, 0.55), graphite, bevel=0.035), *vents)
	k.box("mouth_glow", (0.59, 0.06, 0.36), (-0.27, -0.54, 0.55), glow, bevel=0.01)
	bars = [k.box("mouth_bar", (0.045, 0.055, 0.39), (x, -0.58, 0.55), dark, bevel=0.005)
		for x in (-0.45, -0.33, -0.21, -0.09)]
	# Retain the two original grille nodes, each carrying a pair of bars.
	_batch(k, bars[0], bars[2])
	_batch(k, bars[1], bars[3])
	k.empty("lamp_furnace", (0, -0.7, 0.55))
	k.box("hopper", (0.51, 0.9, 0.44), (0.42, 0, 0.34), body, bevel=0.04)
	k.box("furnace_band", (0.52, 0.92, 0.12), (0.42, 0, 0.59), graphite)
	fins = [k.box("fin", (0.045, 0.08, 0.24), (x, -0.46, 0.34), band, bevel=0.008)
		for x in (0.3, 0.38, 0.46, 0.54)]
	_batch(k, k.cyl("furnace_band2", 0.2, 0.17, (0.42, 0.07, 0.89), band), *fins)
	k.cyl("chimney_shroud", 0.25, 0.2, (0.42, 0.07, 0.73), body, r2=0.23)
	k.cyl("chimney", 0.16, 0.44, (0.42, 0.07, 1.08), dark)
	_batch(k, k.cyl("chimney_lip", 0.21, 0.09, (0.42, 0.07, 1.29), graphite),
		k.cyl("plug", 0.15, 0.05, (0.42, 0.07, 1.35), graphite))
	pipe = [(0.01, 0.07, 0.98), (0.01, 0.07, 1.07), (0.07, 0.07, 1.13), (0.3, 0.07, 1.13)]
	_batch(k, *[k.beam("pipe", a, b, 0.05, dark) for a, b in zip(pipe, pipe[1:])])


def _drill(k):
	ivory = k.finish("drill_ivory", IVORY)
	orange = k.finish("drill_orange", ORANGE)
	steel = k.finish("drill_steel", BRUSHED)
	dark = k.finish("drill_dark", CHARCOAL)
	for x in (-0.43, 0.43):
		k.box("skid", (0.28, 1.17, 0.15), (x, 0, 0.075), dark, bevel=0.025)
	k.box("motor", (0.62, 0.52, 0.4), (0, 0.1, 0.32), ivory, bevel=0.04)
	k.box("stripe", (0.64, 0.54, 0.07), (0, 0.1, 0.25), orange, bevel=0.0)
	for sx in (-1, 1):
		k.box("rail", (0.08, 0.1, 1.45), (sx * 0.36, 0.3, 0.8), dark, bevel=0.015)
	k.box("head", (0.84, 0.3, 0.2), (0, 0.3, 1.42), ivory, bevel=0.03)
	k.cyl("gear_housing", 0.2, 0.28, (0, 0.18, 1.2), steel, rot=(math.pi / 2, 0, 0), seg=24)
	bit = k.empty("anim_drill_bit", (0, -0.1, 0.9))  # rotates around its local Z, bobs down in work
	k.cyl("bit_shaft", 0.07, 0.5, (0, 0, 0.0), steel, seg=16, parent=bit)
	k.cyl("bit_cone", 0.14, 0.62, (0, 0, -0.5), steel, seg=16, r2=0.015, parent=bit)
	for i in range(3):  # spiral flutes as tilted fins
		a = i * math.tau / 3
		k.box("flute", (0.04, 0.2, 0.28), (math.cos(a) * 0.1, math.sin(a) * 0.1, -0.35), steel, rot=(0.3, 0, a), bevel=0.0, parent=bit)
	k.box("hopper", (0.3, 0.3, 0.26), (0.4, -0.25, 0.28), k.finish("drill_bin", BRUSHED), bevel=0.03)
	k.empty("lamp_drill", (0.0, -0.4, 1.55))
	k.sphere("beacon", 0.05, (0.0, -0.4, 1.55), k.mat("emit_beacon", (1.0, 0.35, 0.2), 0.3, emit=2.5))


def _drone_hub(k):
	hull = k.finish("hub_hull", IVORY)
	dark = k.finish("hub_dark", CHARCOAL)
	blue = k.finish("emit_hub", CYAN)
	_plinth(k, 1.3, 1.3, 0.06)
	orange = k.finish("hub_band", ORANGE)
	k.cyl("pad_frame", 0.629, 0.092, (0, 0, 0.106), orange, seg=40, bevel=0.01)
	k.cyl("pad", 0.57, 0.037, (0, 0, 0.15), dark, seg=40, bevel=0.006)
	k.torus("pad_ring", 0.438, 0.028, (0, 0, 0.17), hull)
	k.cyl("tower", 0.2, 1.0, (0, 0.3, 0.7), hull, seg=28, r2=0.15)
	k.cyl("tower_band", 0.21, 0.07, (0, 0.3, 0.95), orange, seg=28, bevel=0.01)
	k.sphere("tower_top", 0.22, (0, 0.3, 1.25), hull, scale=(1, 1, 0.7))
	k.sphere("eye", 0.07, (0, 0.1, 1.28), blue, seg=16)
	k.cyl("mast", 0.015, 0.55, (0, 0.3, 1.6), dark, seg=8)
	k.empty("lamp_hub", (0, 0.1, 1.4))
	for i, a in enumerate((0.9, 2.2, 3.5, 4.8)):  # four marker lights on the pad
		k.sphere("pad_light%d" % i, 0.04, (math.cos(a) * 0.55, math.sin(a) * 0.55, 0.18), blue, seg=8)
	dish = k.cyl("dish", 0.2, 0.05, (0.0, 0.3, 1.5), hull, rot=(0.7, 0, 0), seg=24, r2=0.05)


def _solar(k):
	cell = k.mat("solar_cell", (0.023, 0.093, 0.34), 0.52, 0.06, linear=True)  # deep cobalt
	frame = k.mat("solar_frame", (0.87, 0.82, 0.67), 0.8, 0.0, linear=True)  # matte ivory, the dividers too
	dark = k.finish("solar_post", CHARCOAL)
	ivory = k.finish("solar_box", IVORY)
	k.box("pedestal_foot", (1.36, 1.06, 0.12), (0, 0, 0.06), dark)
	posts = [k.box("post", (0.12, 0.3, 0.57), (x, 0.1, 0.39), ivory, bevel=0) for x in (-0.58, 0.58)]
	_batch(k, *posts)
	hubs = [k.cyl("hub", 0.13, 0.07, (x, 0.1, 0.65), dark, rot=(0, math.pi / 2, 0), seg=12, bevel=0)
		for x in (-0.65, 0.65)]
	_batch(k, k.box("inverter", (1.08, 0.72, 0.22), (0, -0.05, 0.22), ivory), *hubs,
		k.box("socket", (0.42, 0.05, 0.13), (0, -0.42, 0.23), dark, bevel=0),
		k.box("indicator", (0.3, 0.02, 0.06), (0, -0.45, 0.23), k.finish("indicator", CYAN), bevel=0))
	tracker = k.empty("anim_panel", (0, 0.1, 0.65))
	# Face the array toward the front of the colony while retaining the tracker pitch.
	tracker.rotation_euler = (-0.5, 0, math.pi)
	k.box("panel", (1.21, 0.98, 0.105), (0, 0, 0), frame, bevel=0.02, parent=tracker)
	field_width, field_depth = 1.13, 0.9
	k.box("cells", (field_width, field_depth, 0.012), (0, 0, 0.055), cell, bevel=0, parent=tracker)
	for x in (-0.31, 0.31):
		bracket = k.box("back_bracket", (0.065, 0.72, 0.08), (x, 0, -0.07), dark, bevel=0, parent=tracker)
		bolts = [k.cyl("bolt", 0.028, 0.018, (math.copysign(0.57, x), y, 0.058), dark,
			seg=6, bevel=0, parent=tracker) for y in (-0.46, 0.46)]
		_batch(k, bracket, *bolts)
	columns, rows = 6, 4
	for i in range(1, columns):
		x = field_width * (i / columns - 0.5)
		k.box("gridv", (0.016, field_depth, 0.014), (x, 0, 0.06), frame, bevel=0, parent=tracker)
	for j in range(1, rows):
		y = field_depth * (j / rows - 0.5)
		k.box("gridh", (field_width, 0.016, 0.014), (0, y, 0.06), frame, bevel=0, parent=tracker)


def _battery(k):
	enamel = k.mat("battery_glass", (0.98, 0.62, 0.08))
	glow = k.finish("emit_battery", CYAN)
	dark = k.finish("battery_dark", CHARCOAL)
	ivory = k.finish("battery_meter", IVORY)
	_plinth(k, 1.25, 1.1, 0.08)
	rails = [k.box("rail", (0.09, 0.9, 0.44), (x, 0, 0.35), ivory, bevel=0.025) for x in (-0.54, 0.54)]
	_batch(k, k.box("rack", (1.18, 0.98, 0.16), (0, 0, 0.16), ivory), *rails)
	for i, x in enumerate((-0.33, 0.0, 0.33)):
		k.box("cell_glass%d" % i, (0.305, 0.76, 0.74), (x, 0, 0.62), enamel, bevel=0.037)
		k.box("cell_foot%d" % i, (0.31, 0.78, 0.1), (x, 0, 0.28), dark)
		k.box("cell_cap%d" % i, (0.18, 0.05, 0.38), (x, -0.38, 0.51), dark)
		k.box("strip_bezel%d" % i, (0.225, 0.65, 0.05), (x, 0, 0.99), dark)
		segments = [k.box("cell_core%d" % i, (0.155, 0.15, 0.025), (x, y, 1.02), glow, bevel=0)
			for y in (-0.2, 0, 0.2)]
		_batch(k, *segments)
	k.box("bus", (1.0, 0.08, 0.08), (0, 0.41, 0.45), k.finish("bus", BRUSHED), bevel=0.01)
	k.box("meter", (0.46, 0.06, 0.13), (0, -0.49, 0.16), dark, bevel=0.01)
	k.box("meter_led", (0.3, 0.02, 0.05), (0, -0.52, 0.16), k.finish("emit_led", CYAN), bevel=0)
	k.empty("lamp_battery", (0, -0.55, 0.9))


def _pod_window(k, center, radii, glass, trim):
	"""Wrap both parts onto the same ellipsoid so the hull cannot cut through the lens."""
	from mathutils import Vector
	yaw, pitch = 0.18, 0.60
	right = Vector((math.cos(yaw), math.sin(yaw), 0))
	front = Vector((math.sin(yaw), -math.cos(yaw), 0))
	normal = front * math.cos(pitch) + Vector((0, 0, math.sin(pitch)))
	up = normal.cross(right)
	origin = Vector(center)
	axes = Vector(radii)
	radius = 0.30
	lens = k.sphere("window", radius, (0, 0, 0), glass, scale=(1, 1, 0.12))
	rim = k.torus("window_rim", radius, 0.035, (0, 0, 0), trim)
	for part in (lens, rim):
		for vertex in part.data.vertices:
			x, y, z = vertex.co
			# Map a circular disk onto the unit sphere, then stretch it with the hull.
			tangent = (right * x + up * y) / radii[0]
			direction = tangent + normal * math.sqrt(1 - tangent.length_squared)
			vertex.co = origin + axes * direction + direction * (0.02 + z)
		part.data.update()


def _crash_pod(k):
	hull = k.finish("pod_hull", IVORY)
	scorch = k.mat("pod_scorch", (0.22, 0.20, 0.20), 0.7, 0.3)
	glass = k.finish("emit_pod_window", ((.008, .135, .16), .32, .04, .26))
	trim = k.finish("pod_trim", ORANGE)
	k.cyl("scorch", 1.0, 0.04, (0, 0.1, 0.02), k.mat("pod_scorch_ground", (0.18, 0.14, 0.11), 0.95), seg=48, bevel=0.0)
	center = (0, 0.1, 0.66)
	radii = (0.85, 0.85 * 1.15, 0.85 * 0.78)
	k.sphere("hull", 1.0, center, hull, scale=radii, seg=48)
	k.sphere("nose_scorch", 0.5, (0, 0.45, 0.52), scorch, scale=(1.0, 0.7, 0.8))
	# Follow the elliptical hull below the lens, with a rounded lower edge.
	belt = k.torus("hull_ring", .824, .046, (0, center[1], .51), trim)
	for vertex in belt.data.vertices:
		vertex.co.y *= radii[1] / radii[0]
		vertex.co.z *= 1.65
	belt.data.update()
	_pod_window(k, center, radii, glass, trim)
	k.box("hatch", (0.5, 0.05, 0.42), (-0.35, -0.8, 0.55), trim, rot=(0, 0, 0.35), bevel=0.02)
	k.cyl("antenna", 0.02, 0.7, (-0.4, 0.2, 1.3), k.finish("pod_ant", BRUSHED), seg=8)
	k.sphere("antenna_tip", 0.05, (-0.4, 0.2, 1.67), k.mat("emit_pod_tip", (1.0, 0.4, 0.3), 0.3, emit=2.5), seg=10)
	k.empty("lamp_pod", (0.15, -0.9, 0.95))


def _drone(k):
	hull = k.finish("drone_hull", IVORY)
	dark = k.finish("drone_dark", CHARCOAL)
	eye = k.finish("emit_drone_eye", CYAN)
	k.sphere("body", 0.16, (0, 0, 0.0), hull, scale=(1.0, 1.1, 0.8), seg=24)
	k.sphere("eye", 0.07, (0, -0.15, 0.02), eye, scale=(1.0, 0.5, 1.0), seg=12)
	blue = k.mat("drone_belly", (0.025, 0.26, 0.54), 0.48, 0.1, linear=True)
	k.sphere("belly", 0.142, (0, 0, -0.065), blue, scale=(1.03, 1.12, 0.6), seg=24)
	k.box("claw_mount", (0.1, 0.1, 0.05), (0, 0, -0.17), dark, bevel=0.01)
	for i, (sx, sy) in enumerate(((-1, -1), (1, -1), (-1, 1), (1, 1))):
		x, y = sx * 0.28, sy * 0.28
		a = math.atan2(sy, sx)
		k.box("arm%d" % i, (0.3, 0.035, 0.03), (x / 2, y / 2, 0.06), dark, rot=(0, 0, a), bevel=0.005)
		k.cyl("motor_pod%d" % i, 0.061, 0.066, (x, y, 0.048), hull, seg=12, bevel=0.007)
		rotor = k.empty("anim_rotor_%d" % i, (x, y, 0.1))
		k.cyl("rotor_hub", 0.025, 0.04, (0, 0, 0), dark, seg=10, parent=rotor)
		k.box("rotor_blade", (0.24, 0.035, 0.008), (0, 0, 0.025), k.mat("rotor_blade", (0.7, 0.8, 0.9), 0.3), bevel=0.0, parent=rotor)
	k.empty("lamp_drone", (0, -0.2, 0.0))


def _shore_pump(k):
	hull = k.finish("pump_hull", IVORY)
	dark = k.finish("pump_dark", CHARCOAL)
	steel = k.finish("pump_steel", BRUSHED)
	glass = k.finish("emit_level", CYAN)
	trim = k.finish("pump_trim", BRUSHED)
	_plinth(k, 1.2, 1.1, 0.06)
	for sx in (-1, 1):  # four short legs
		for sy in (-1, 1):
			k.box("leg", (0.09, 0.09, 0.3), (sx * 0.3, sy * 0.24, 0.2), dark, bevel=0.012)
	k.box("housing", (0.84, 0.66, 0.46), (0, 0.04, 0.57), hull, bevel=0.05)
	k.box("housing_lid", (0.9, 0.72, 0.06), (0, 0.04, 0.83), trim, bevel=0.02)
	k.box("motor", (0.34, 0.3, 0.26), (-0.18, 0.08, 1.0), k.finish("pump_motor", ORANGE), bevel=0.04)
	k.cyl("motor_cap", 0.1, 0.08, (-0.18, 0.08, 1.16), dark, seg=16, bevel=0.01)
	k.cyl("outlet", 0.08, 0.5, (0.18, 0.2, 1.0), steel, seg=16)  # pipe stub up and out the back
	k.cyl("sight_back", 0.1, 0.5, (0.2, -0.3, 0.6), dark, seg=16, bevel=0.01)
	k.cyl("sight_tube", 0.07, 0.44, (0.2, -0.3, 0.6), glass, seg=16, bevel=0.0)
	k.cyl("sight_cap_top", 0.105, 0.05, (0.2, -0.3, 0.86), steel, seg=16, bevel=0.008)
	k.cyl("sight_cap_bot", 0.105, 0.05, (0.2, -0.3, 0.34), steel, seg=16, bevel=0.008)
	k.empty("lamp_pump", (0.2, -0.45, 0.9))
	k.cyl("intake", 0.07, 0.5, (0, -0.5, 0.35), steel, rot=(-0.64, 0, 0), seg=16)  # angled down out of the front
	k.cyl("intake_mouth", 0.11, 0.1, (0, -0.64, 0.17), dark, rot=(-0.64, 0, 0), seg=16, r2=0.07)
	k.torus("intake_flange", 0.075, 0.018, (0, -0.37, 0.6), dark, rot=(-0.64, 0, 0))
	wheel = k.empty("anim_wheel", (0.52, 0.04, 0.62))  # flywheel on the side, spins around its local Z
	wheel.rotation_euler = (0, math.pi / 2, 0)
	k.torus("wheel_rim", 0.2, 0.03, (0, 0, 0), dark, parent=wheel)
	k.cyl("wheel_hub", 0.06, 0.07, (0, 0, 0), steel, seg=14, parent=wheel)
	for i in range(3):
		a = i * math.pi / 3
		k.box("wheel_spoke", (0.38, 0.03, 0.03), (0, 0, 0), dark, rot=(0, 0, a), bevel=0.0, parent=wheel)


def _silo(k):
	hull = k.finish("silo_hull", IVORY)
	dark = k.finish("silo_dark", CHARCOAL)
	steel = k.finish("silo_steel", BRUSHED)
	band = k.finish("silo_band", ORANGE)
	glow = k.finish("emit_fill", CYAN)
	blue = k.finish("emit_pad", CYAN)
	k.cyl("plinth", 1.26, 0.1, (0, 0, 0.05), k.finish("plinth", CHARCOAL), seg=48, bevel=0.02)
	k.cyl("body", 1.0, 2.4, (0, 0, 1.3), hull, seg=48, bevel=0.02)
	for z in (0.21, 0.7, 2.19, 2.49):
		k.torus("rib", 1.015, 0.035, (0, 0, z), dark)
	k.cyl("upper_band", 1.03, .15, (0, 0, 2.4), band, seg=48, bevel=.012)
	k.cyl("band", 1.03, 0.3, (0, 0, 0.5), band, seg=48, bevel=0.01)
	k.cyl("cap", 1.0, 0.5, (0, 0, 2.75), hull, seg=48, r2=0.86)
	k.cyl("cap_ring", 0.59, 0.06, (0, 0, 3.02), dark, seg=40, bevel=0.01)
	k.cyl("pad", 0.46, 0.05, (0, 0, 3.07), dark, seg=40, bevel=0.01)
	# Batch the roof fasteners and vertical stays into a single steel mesh.
	bolts = []
	for i in range(10):
		a = math.tau * i / 10
		bolts.append(k.cyl("roof_bolt", .055, .05, (.735*math.cos(a), .735*math.sin(a), 3.01),
			steel, seg=6, bevel=0))
	stays = []
	for i in range(10):
		angle = math.tau * i / 10
		stays.append(k.box("stay", (0.08, 0.065, 2.31), (1.035 * math.cos(angle), 1.035 * math.sin(angle), 1.35),
			steel, rot=(0, 0, angle), bevel=0.008))
	_batch(k, *bolts, *stays)
	k.torus("pad_ring", 0.36, 0.02, (0, 0, 3.11), blue)
	k.empty("lamp_pad", (0, 0, 3.3))
	for sx in (-1, 1):  # ladder up the front
		k.box("ladder_rail", (0.05, 0.05, 2.5), (sx * 0.2, -1.03, 1.3), steel, bevel=0.008)
	for i in range(11):
		k.box("ladder_rung", (0.4, 0.04, 0.04), (0, -1.03, 0.3 + i * 0.22), steel, bevel=0.0)
	k.box("hatch_frame", (0.62, 0.1, 0.72), (0, 1.02, 0.58), dark, bevel=0.03)
	k.box("hatch", (0.5, 0.06, 0.6), (0, 1.08, 0.58), k.finish("silo_hatch", CYAN[:3]), bevel=0.02)
	k.cyl("hatch_wheel", 0.08, 0.04, (0, 1.13, 0.58), steel, rot=(math.pi / 2, 0, 0), seg=16)
	k.box("fill_frame", (0.26, 0.1, 1.16), (-0.55, -0.9, 1.47), dark, rot=(0, 0, -0.5))
	windows = [k.box("fill_window", (0.15, 0.05, 0.18), (-0.58, -0.96, z), glow, rot=(0, 0, -0.5), bevel=0)
		for z in (1.095, 1.345, 1.595, 1.845)]
	_batch(k, *windows)


def _burner_gen(k):
	hull = k.finish("burner_hull", IVORY)
	dark = k.finish("burner_dark", CHARCOAL)
	steel = k.finish("burner_steel", BRUSHED)
	fire = k.mat("emit_fire", AMBER, 0.4, emit=3.2)
	enamel = k.finish("burner_hopper", ORANGE)
	for x in (-0.94, 1.0):
		for y in (-0.37, 0.37):
			k.box("foot", (0.39, 0.27, 0.12), (x, y, 0.06), dark, bevel=0.01)
	k.box("firebox", (1.4, 0.95, 0.78), (-0.5, 0.0, 0.46), hull, bevel=0.05)
	k.box("firebox_top", (1.5, 1.02, 0.07), (-0.5, 0.0, 0.88), enamel, bevel=0.02)
	k.box("grate_frame", (0.96, 0.08, 0.4), (-0.5, -0.5, 0.45), dark, bevel=0.03)
	k.box("grate_glow", (0.8, 0.05, 0.26), (-0.5, -0.54, 0.45), fire, bevel=0.0)
	for i in range(5):  # grate bars
		k.box("grate_bar", (0.025, 0.06, 0.28), (-0.82 + i * 0.16, -0.56, 0.45), dark, bevel=0.0)
	k.empty("lamp_fire", (-0.5, -0.8, 0.5))
	k.cyl("stack", 0.105, 0.74, (-0.85, 0.15, 1.25), dark, seg=20)
	k.cyl("stack_shroud", 0.151, 0.34, (-0.85, 0.15, 1.12), hull, seg=20, r2=0.125)
	k.cyl("stack_lip", 0.17, 0.05, (-0.85, 0.15, 1.52), steel, seg=20, bevel=0.01)
	cap = k.empty("anim_cap", (-0.85, 0.15, 1.62))  # spinning heat cap
	k.cyl("cap_dome", 0.1, 0.1, (0, 0, 0), steel, seg=16, r2=0.02, bevel=0.005, parent=cap)
	for i in range(4):
		a = i * math.pi / 2
		k.box("cap_fin", (0.2, 0.025, 0.07), (math.cos(a) * 0.1, math.sin(a) * 0.1, -0.02), steel, rot=(0, 0.3, a), bevel=0.0, parent=cap)
	k.box("grate_eyebrow", (1.05, 0.14, 0.08), (-0.5, -0.47, 0.68), hull, bevel=0.015)
	k.box("fuel_body", (0.7, 0.85, 0.6), (0.85, 0.0, 0.38), hull, bevel=0.04)
	k.cyl("hopper", 0.4, 0.55, (0.85, 0.05, 1.0), enamel, seg=24, r2=0.14)
	k.torus("hopper_lip", 0.4, 0.03, (0.85, 0.05, 1.27), dark)
	k.cyl("hopper_lid", 0.2, 0.05, (0.85, 0.05, 1.3), dark, rot=(0.0, 0.3, 0), seg=16, bevel=0.01)
	k.cyl("feed_pipe", 0.06, 0.55, (0.3, 0.0, 0.52), steel, rot=(0, math.pi / 2, 0), seg=14)
	k.cyl("cable_reel", 0.24, 0.26, (1.0, -0.53, 0.36), dark, rot=(math.pi / 2, 0, 0), seg=24)
	k.cyl("cable_coil", 0.2, 0.2, (1.0, -0.53, 0.36), k.mat("burner_cable", RUBBER, 0.7), rot=(math.pi / 2, 0, 0), seg=24, bevel=0.0)
	k.cyl("reel_hub", 0.07, 0.34, (1.0, -0.53, 0.36), steel, rot=(math.pi / 2, 0, 0), seg=12, bevel=0.0)
	k.box("reel_stand", (0.5, 0.08, 0.1), (1.0, -0.53, 0.1), dark, bevel=0.01)


def _refinery(k):
	"""2x2 footprint (about 2.6 m wide): two tanks, a column, pipe bridges and an open stirring vat."""
	hull = k.finish("ref_hull", IVORY)
	dark = k.finish("ref_dark", CHARCOAL)
	pipe = k.finish("ref_pipe", BRUSHED)
	sulfur = k.finish("ref_band", ORANGE)
	glass = k.mat("emit_glass", (0.70, 0.92, 0.25), 0.2, emit=1.6)
	_plinth(k, 2.7, 2.5, 0.1)
	for i, x in enumerate((-0.75, 0.2)):  # two upright tanks
		k.cyl("tank%d" % i, 0.42, 1.9, (x, 0.55, 1.05), hull, seg=32)
		k.sphere("tank_top%d" % i, 0.42, (x, 0.55, 2.0), hull, scale=(1, 1, 0.4))
		k.torus("tank_band%d" % i, 0.425, 0.04, (x, 0.55, 0.7 + i * 0.4), sulfur if i == 0 else dark)
		k.torus("tank_band_b%d" % i, 0.425, 0.03, (x, 0.55, 1.5), dark)
	k.cyl("column", 0.2, 2.4, (1.0, 0.7, 1.3), k.finish("ref_column", BRUSHED), seg=24)
	k.sphere("column_top", 0.2, (1.0, 0.7, 2.5), hull, scale=(1, 1, 0.5), seg=20)
	for z in (0.7, 1.3, 1.9):
		k.torus("column_ring", 0.21, 0.02, (1.0, 0.7, z), dark)
	k.cyl("bridge_a", 0.06, 1.0, (-0.28, 0.55, 1.75), pipe, rot=(0, math.pi / 2, 0), seg=14)
	k.cyl("bridge_b", 0.06, 0.95, (0.6, 0.62, 1.95), pipe, rot=(0, math.pi / 2, 0), seg=14)
	k.cyl("riser", 0.06, 0.5, (0.6, 0.62, 1.7), pipe, seg=14)
	for x in (-0.75, 0.2):  # valve wheels low on the tanks
		k.cyl("valve_stem", 0.03, 0.2, (x, -0.0, 0.5), pipe, rot=(math.pi / 2, 0, 0), seg=10)
		k.torus("valve_wheel", 0.1, 0.02, (x, -0.13, 0.5), sulfur, rot=(math.pi / 2, 0, 0))
	# open stirring vat at the front
	k.cyl("vat", 0.6, 0.5, (-0.1, -0.7, 0.35), k.mat("ref_vat", (0.40, 0.37, 0.44), 0.55, 0.45), seg=32)
	k.cyl("vat_liquid", 0.52, 0.04, (-0.1, -0.7, 0.58), glass, seg=32, bevel=0.0)
	k.torus("vat_rim", 0.6, 0.04, (-0.1, -0.7, 0.6), dark)
	paddle = k.empty("anim_paddle", (-0.1, -0.7, 0.66))  # spins around Z
	k.cyl("paddle_shaft", 0.03, 0.5, (0, 0, 0.2), dark, seg=10, parent=paddle)
	for sx in (-1, 1):
		k.box("paddle_blade", (0.32, 0.06, 0.02), (sx * 0.18, 0, 0.0), dark, bevel=0.005, parent=paddle)
	k.box("sight_glass", (0.3, 0.04, 0.5), (0.2, 0.08, 1.0), glass, bevel=0.0)
	k.empty("lamp_refinery", (0.2, -0.3, 1.2))


def _fabricator(k):
	"""2x2 footprint, low workshop: glass roof strip, a gantry arm over the work bed, blue status strip."""
	hull = k.finish("fab_hull", IVORY)
	dark = k.finish("fab_dark", CHARCOAL)
	blue = k.finish("emit_status", CYAN)
	glass = k.mat("fab_roof", GLASS, 0.1, 0.0, alpha=0.55)
	steel = k.finish("fab_steel", BRUSHED)
	_plinth(k, 2.7, 2.5, 0.1)
	k.box("base", (2.4, 2.1, 0.7), (0, 0.1, 0.45), hull, bevel=0.05)
	k.box("front_panel", (2.3, 0.05, 0.4), (0, -0.96, 0.45), dark, bevel=0.01)
	k.box("status_strip", (1.9, 0.04, 0.07), (0, -1.0, 0.7), blue, bevel=0.0)
	k.box("back_wall", (2.4, 0.15, 1.3), (0, 1.05, 1.05), hull, bevel=0.04)
	for sx in (-1, 1):  # side posts and a roof frame
		k.box("post", (0.12, 1.9, 1.1), (sx * 1.14, 0.1, 1.25), hull, bevel=0.03)
	k.box("roof_frame", (2.4, 2.0, 0.08), (0, 0.1, 1.82), dark, bevel=0.02)
	k.box("roof_glass", (2.0, 1.6, 0.04), (0, 0.1, 1.86), glass, bevel=0.0)
	k.box("work_bed", (1.8, 1.1, 0.12), (0, -0.1, 0.8), dark, bevel=0.03)
	k.box("bed_part", (0.5, 0.4, 0.14), (-0.3, -0.1, 0.93), k.finish("fab_part", BRUSHED), bevel=0.03)
	k.box("rail", (2.1, 0.08, 0.08), (0, -0.62, 1.55), steel, bevel=0.01)
	k.box("rail_b", (2.1, 0.08, 0.08), (0, 0.42, 1.55), steel, bevel=0.01)
	gantry = k.empty("anim_gantry", (0.3, -0.1, 1.55))  # slides along X
	k.box("gantry_beam", (0.14, 1.1, 0.12), (0, 0, 0), hull, bevel=0.02, parent=gantry)
	k.box("gantry_head", (0.22, 0.22, 0.3), (0, 0, -0.2), dark, bevel=0.03, parent=gantry)
	k.cyl("gantry_tool", 0.03, 0.3, (0, 0, -0.5), steel, seg=10, parent=gantry)
	k.sphere("work_light", 0.07, (-0.8, -0.5, 1.7), k.mat("emit_worklight", (1.0, 0.95, 0.8), 0.2, emit=3.0), seg=10)
	k.empty("lamp_work", (-0.8, -0.5, 1.6))

def _habitat(k):
	"""2x2 footprint, about 2.2 m tall: a cosy rounded dome on a low ring wall, a front door with a small
	porch roof, two round amber windows, a porch lamp, a short antenna and a planter by the door."""
	hull = k.finish("hab_hull", IVORY)
	wall = k.mat("hab_wall", (0.36, 0.56, 0.56), 0.55, 0.15)
	dark = k.finish("hab_dark", CHARCOAL)
	steel = k.finish("hab_steel", BRUSHED)
	warm = k.finish("hab_trim", ORANGE)
	door = k.mat("hab_door", WOOD, 0.6)
	glow = k.mat("emit_window", (1.0, 0.72, 0.30), 0.3, emit=0.6)
	lamp = k.mat("emit_lamp", (1.0, 0.85, 0.5), 0.3, emit=1.2)
	R = 1.2
	base = 0.62  # height of the ring wall
	rise = 1.25  # dome height as a multiple of R
	k.cyl("plinth", 1.42, 0.1, (0, 0, 0.05), k.finish("plinth", CHARCOAL), seg=48, bevel=0.02)
	k.cyl("ring_wall", R + 0.06, base - 0.1, (0, 0, 0.1 + (base - 0.1) / 2), wall, seg=48, bevel=0.02)
	k.torus("ring_trim", R + 0.07, 0.04, (0, 0, base - 0.02), warm)
	k.dome("dome", R, (0, 0, base - 0.02), hull, height_scale=rise)
	for t in (math.radians(32), math.radians(62)):  # latitude ribs
		k.torus("rib", R * math.cos(t), 0.022, (0, 0, base - 0.02 + R * rise * math.sin(t)), dark)
	k.cyl("cap", 0.22, 0.08, (0, 0, base - 0.02 + R * rise + 0.0), dark, seg=24, bevel=0.01)
	# front door under a small porch roof
	k.box("vestibule", (0.96, 0.56, 1.3), (0, -1.1, 0.75), wall, bevel=0.04)
	k.box("porch_roof", (1.1, 0.75, 0.08), (0, -1.3, 1.42), warm, rot=(0.14, 0, 0), bevel=0.03)
	k.box("door_frame", (0.72, 0.06, 1.08), (0, -1.37, 0.64), dark, bevel=0.02)
	k.box("door", (0.6, 0.06, 1.0), (0, -1.4, 0.62), door, bevel=0.02)
	k.box("door_window", (0.26, 0.04, 0.26), (0, -1.44, 0.86), glow, bevel=0.0)
	k.sphere("door_knob", 0.03, (0.2, -1.45, 0.56), steel, seg=10)
	k.box("step", (0.8, 0.34, 0.07), (0, -1.58, 0.075), dark, bevel=0.015)
	k.sphere("porch_lamp", 0.06, (0.0, -1.5, 1.3), lamp, seg=12)
	k.empty("lamp_porch", (0.0, -1.55, 1.25))
	# two round windows on the dome shoulders
	for sgn in (-1, 1):
		a = sgn * math.radians(48)
		rr = 1.07
		pos = (math.sin(a) * rr, -math.cos(a) * rr, 1.4)
		k.cyl("window_frame", 0.2, 0.1, pos, dark, rot=(math.pi / 2, 0, a), seg=24, bevel=0.01)
		pos2 = (math.sin(a) * (rr + 0.06), -math.cos(a) * (rr + 0.06), 1.4)
		k.cyl("window", 0.15, 0.06, pos2, glow, rot=(math.pi / 2, 0, a), seg=24, bevel=0.0)
	# antenna on the back of the dome
	k.cyl("antenna_mast", 0.02, 0.6, (0.5, 0.55, 1.95), steel, seg=10, bevel=0.0)
	k.box("antenna_arm", (0.26, 0.02, 0.02), (0.5, 0.55, 2.12), steel, bevel=0.0)
	k.sphere("antenna_tip", 0.035, (0.5, 0.55, 2.26), k.mat("emit_antenna", (1.0, 0.4, 0.3), 0.3, emit=2.0), seg=10)
	# planter box beside the door
	k.box("planter", (0.5, 0.26, 0.24), (-0.9, -1.42, 0.2), door, bevel=0.02)
	k.box("planter_soil", (0.44, 0.2, 0.04), (-0.9, -1.42, 0.33), k.mat("hab_soil", (0.30, 0.20, 0.14), 0.9), bevel=0.0)
	leaf = k.mat("hab_leaf", (0.34, 0.62, 0.30), 0.6)
	for i, (dx, h) in enumerate(((-0.14, 0.2), (0.0, 0.28), (0.14, 0.18))):
		k.sphere("planter_leaf%d" % i, 0.09, (-0.9 + dx, -1.42, 0.38 + h * 0.5), leaf, scale=(1, 1, 1.4), seg=12)
	k.sphere("planter_bud", 0.04, (-0.9, -1.42, 0.7), warm, seg=10)


def _signal_spire(k):
	"""3x3 footprint, about 6 m tall: four buttress feet on a round plinth, a tapering lattice tower,
	a turning ring (anim_ring) two thirds up and a faceted crystal lens (emit_lens) on top."""
	hull = k.finish("spire_hull", IVORY)
	dark = k.finish("spire_dark", CHARCOAL)
	steel = k.finish("spire_steel", BRUSHED)
	warm = k.finish("spire_trim", ORANGE)
	lens = k.mat("emit_lens", AMBER, 0.1, emit=1.0)
	k.cyl("plinth", 2.1, 0.16, (0, 0, 0.08), k.finish("plinth", CHARCOAL), seg=48, bevel=0.02)
	k.cyl("plinth_top", 1.75, 0.08, (0, 0, 0.2), dark, seg=48, bevel=0.015)
	base_r, top_r = 1.35, 0.32  # half width of the square tower at the base and at the platform
	z0, z1 = 0.3, 4.9
	def half(z):
		return base_r + (top_r - base_r) * (z - z0) / (z1 - z0)
	corners = [(-1, -1), (1, -1), (1, 1), (-1, 1)]
	for i, (sx, sy) in enumerate(corners):  # four legs with a buttress foot each
		k.beam("leg%d" % i, (sx * base_r, sy * base_r, z0), (sx * top_r, sy * top_r, z1), 0.07, steel)
		k.box("foot%d" % i, (0.5, 0.5, 0.42), (sx * (base_r + 0.12), sy * (base_r + 0.12), 0.4), hull, bevel=0.05)
		k.box("foot_cap%d" % i, (0.56, 0.56, 0.07), (sx * (base_r + 0.12), sy * (base_r + 0.12), 0.63), warm, bevel=0.02)
	levels = [0.3, 1.5, 2.7, 3.8, 4.9]
	for z in levels[1:]:  # square frames
		h = half(z)
		for i in range(4):
			(ax, ay), (bx, by) = corners[i], corners[(i + 1) % 4]
			k.beam("frame", (ax * h, ay * h, z), (bx * h, by * h, z), 0.045, steel)
	for lo, hi in zip(levels[:-1], levels[1:]):  # cross braces on the four faces
		hl, hh = half(lo), half(hi)
		for i in range(4):
			(ax, ay), (bx, by) = corners[i], corners[(i + 1) % 4]
			k.beam("brace", (ax * hl, ay * hl, lo), (bx * hh, by * hh, hi), 0.03, dark)
	k.cyl("mast", 0.1, 4.8, (0, 0, 2.6), steel, seg=16, bevel=0.0)
	k.cyl("core", 0.28, 0.9, (0, 0, 0.75), hull, seg=24, bevel=0.02)
	k.box("door", (0.34, 0.05, 0.5), (0, -0.28, 0.6), k.mat("spire_door", WOOD, 0.6), bevel=0.02)
	k.sphere("core_lamp", 0.05, (0, -0.3, 0.98), k.mat("emit_lamp", (1.0, 0.85, 0.5), 0.3, emit=1.0), seg=10)
	k.empty("lamp_door", (0, -0.5, 0.95))
	ring = k.empty("anim_ring", (0, 0, 3.9))  # turns around its local Z
	k.torus("ring", 0.95, 0.07, (0, 0, 0), warm, parent=ring)
	for i in range(4):
		a = i * math.pi / 2
		k.box("ring_spoke", (0.8, 0.05, 0.05), (math.cos(a) * 0.5, math.sin(a) * 0.5, 0), dark, rot=(0, 0, a), bevel=0.0, parent=ring)
		k.sphere("ring_node", 0.1, (math.cos(a) * 0.95, math.sin(a) * 0.95, 0), hull, parent=ring, seg=12)
	k.cyl("platform", 0.45, 0.1, (0, 0, 5.0), dark, seg=24, bevel=0.015)
	k.cyl("cradle", 0.3, 0.3, (0, 0, 5.18), steel, seg=8, r2=0.22, bevel=0.01)
	k.cyl("lens_top", 0.3, 0.55, (0, 0, 5.62), lens, seg=6, r2=0.0, bevel=0.0)
	k.cyl("lens_bottom", 0.3, 0.3, (0, 0, 5.2), lens, seg=6, r2=0.0, rot=(math.pi, 0, 0), bevel=0.0)
	k.empty("lamp_lens", (0, 0, 5.5))


def _vein_extractor(k):
	"""2x2 footprint, about 2.8 m tall: open steel frame tower over a bore, big rotating head,
	ore chute into a side bin, hazard stripes on the base, beacon on top."""
	hull = k.finish("vex_hull", IVORY)
	dark = k.finish("vex_dark", CHARCOAL)
	steel = k.finish("vex_steel", BRUSHED)
	hazard = k.finish("vex_hazard", ORANGE)
	ore = k.mat("vex_ore", (0.55, 0.40, 0.30), 0.85)
	beacon = k.mat("emit_beacon", (1.0, 0.45, 0.25), 0.2, emit=3.0)
	_plinth(k, 2.7, 2.5, 0.1)
	k.box("base", (2.2, 2.0, 0.35), (0, 0, 0.27), hull, bevel=0.05)
	for i in range(6):  # hazard stripes along the front edge of the base
		k.box("stripe", (0.2, 0.04, 0.3), (-0.9 + i * 0.36, -1.02, 0.27), hazard if i % 2 == 0 else dark, bevel=0.0)
	k.cyl("bore_collar", 0.62, 0.14, (0, 0, 0.5), dark, seg=32)
	k.cyl("bore", 0.42, 0.06, (0, 0, 0.58), k.mat("vex_bore", RUBBER, 0.9), seg=32, bevel=0.0)
	for sx in (-1, 1):  # four tower legs with cross braces
		for sy in (-1, 1):
			k.box("leg", (0.12, 0.12, 2.3), (sx * 0.75, sy * 0.75, 1.6), steel, bevel=0.02)
	for z in (1.0, 1.8, 2.6):
		for sy in (-1, 1):
			k.box("brace_x", (1.62, 0.07, 0.07), (0, sy * 0.75, z), steel, bevel=0.01)
		for sx in (-1, 1):
			k.box("brace_y", (0.07, 1.62, 0.07), (sx * 0.75, 0, z), steel, bevel=0.01)
	for sy in (-1, 1):  # diagonal braces on the front and back
		k.box("diag", (0.05, 0.05, 1.7), (0, sy * 0.75, 1.4), steel, rot=(0, math.radians(35), 0), bevel=0.01)
	k.box("top_deck", (1.8, 1.8, 0.12), (0, 0, 2.78), hull, bevel=0.03)
	head = k.empty("anim_head", (0, 0, 1.55))  # spins around Z
	k.cyl("head_shaft", 0.1, 1.5, (0, 0, 0.0), steel, seg=16, parent=head)
	k.cyl("head_hub", 0.38, 0.4, (0, 0, -0.5), dark, seg=24, parent=head)
	for i in range(3):
		a = i * 2 * math.pi / 3
		k.box("head_tooth", (0.14, 0.5, 0.2), (math.cos(a) * 0.38, math.sin(a) * 0.38, -0.6), hazard,
			rot=(0, 0, a - math.pi / 2), bevel=0.02, parent=head)
	k.cyl("motor", 0.3, 0.35, (0, 0, 3.0), hull, seg=24)
	k.cyl("motor_cap", 0.2, 0.12, (0, 0, 3.22), dark, seg=24)
	k.sphere("beacon", 0.09, (0.6, 0.6, 2.95), beacon, seg=12)
	k.empty("lamp_beacon", (0.6, 0.6, 3.0))
	# ore chute sliding into a bin on the right side
	k.box("chute", (0.9, 0.28, 0.08), (1.05, -0.5, 0.75), dark, rot=(0, math.radians(-25), 0), bevel=0.01)
	k.box("bin", (0.7, 0.8, 0.5), (1.5, -0.5, 0.35), steel, bevel=0.03)
	k.box("bin_ore", (0.6, 0.7, 0.05), (1.5, -0.5, 0.62), ore, bevel=0.0)


def _grow_dome(k):
	"""2x2 footprint, about 2.0 m tall: glass half dome on a hull ring, planter beds with leafy
	plants inside, a water tank at the side and a warm grow light."""
	hull = k.finish("gd_hull", IVORY)
	dark = k.finish("gd_dark", CHARCOAL)
	soil = k.mat("gd_soil", (0.34, 0.22, 0.15), 0.9)
	leaf = k.mat("gd_leaf", (0.30, 0.62, 0.30), 0.6)
	leaf2 = k.mat("gd_leaf2", (0.45, 0.72, 0.32), 0.6)
	glass = k.mat("gd_glass", (0.70, 0.90, 0.95), 0.05, 0.0, alpha=0.25)
	tank = k.mat("gd_tank", (0.40, 0.62, 0.72), 0.3, 0.3)
	lamp = k.mat("emit_lamp_grow", (1.0, 0.82, 0.55), 0.2, emit=3.0)
	_plinth(k, 2.7, 2.5, 0.1)
	k.cyl("ring", 1.12, 0.3, (-0.1, 0, 0.25), hull, seg=48)
	k.torus("ring_trim", 1.12, 0.05, (-0.1, 0, 0.4), dark)
	for i, y in enumerate((-0.4, 0.4)):  # two planter beds with plants
		k.box("bed%d" % i, (1.4, 0.55, 0.2), (-0.1, y, 0.5), dark, bevel=0.03)
		k.box("soil%d" % i, (1.3, 0.45, 0.06), (-0.1, y, 0.62), soil, bevel=0.0)
		for j in range(4):
			x = -0.6 + j * 0.34
			h = 0.3 + 0.1 * ((i + j) % 3)
			k.cyl("stem", 0.03, h, (x, y, 0.65 + h / 2), leaf, seg=8)
			k.sphere("leaf", 0.2, (x, y, 0.65 + h), leaf if (i + j) % 2 else leaf2, scale=(1.0, 1.0, 0.55), seg=14)
			k.sphere("leaf_b", 0.13, (x + 0.09, y - 0.07, 0.65 + h + 0.12), leaf2, scale=(1.0, 1.0, 0.6), seg=10)
	k.box("grow_bar", (1.2, 0.08, 0.05), (-0.1, 0, 1.25), lamp, bevel=0.0)
	k.box("grow_arm", (0.05, 0.05, 0.3), (-0.1, 0, 1.4), dark, bevel=0.0)
	k.empty("lamp_grow", (-0.1, 0, 1.2))
	# glass dome (alpha) over the ring, with hull ribs
	k.sphere("glass_dome", 1.1, (-0.1, 0, 0.4), glass, scale=(1.0, 1.0, 0.95), seg=40)
	for i in range(3):
		a = i * math.pi / 3
		k.torus("rib", 1.1, 0.025, (-0.1, 0, 0.4), hull, rot=(math.pi / 2, 0, a))
	# water tank beside the dome
	k.cyl("tank", 0.32, 1.1, (1.1, 0.35, 0.65), tank, seg=24)
	k.sphere("tank_top", 0.32, (1.1, 0.35, 1.2), tank, scale=(1, 1, 0.4), seg=20)
	k.torus("tank_band", 0.33, 0.03, (1.1, 0.35, 0.5), dark)
	k.cyl("tank_pipe", 0.05, 0.7, (0.85, 0.2, 0.5), dark, rot=(0, math.pi / 2, 0), seg=10)


def _power_pole(k):
	hull = k.finish("ivory", IVORY)
	trim = k.finish("slate", CHARCOAL)
	orange = k.finish("orange", ORANGE)
	soil = k.mat("soil", (0.53, 0.39, 0.26), rough=1.0)
	status = k.mat("emit_status", (0.30, 1.0, 0.16), emit=1.4)
	lamp_height = 2.64

	k.cyl("soil_pad", 0.58, 0.06, (0, 0, 0.03), soil, seg=9, r2=0.49, bevel=0)
	k.box("foot", (0.69, 0.69, 0.14), (0, 0, 0.12), trim, bevel=0.025)
	k.cyl("socket", 0.25, 0.5, (0, 0, 0.42), hull, seg=12, r2=0.21)
	k.cyl("stripe", 0.215, 0.11, (0, 0, 0.71), orange, seg=12)
	k.cyl("mast", 0.194, 1.68, (0, 0, 1.58), hull, seg=12, r2=0.166)
	for height in (0.89, 0.97, 1.05):
		k.box("vent", (0.12, 0.03, 0.04), (0, -0.18, height), trim, bevel=0)
	for height in (2.40, 2.88):
		k.cyl("collar", 0.315, 0.12, (0, 0, height), trim, seg=16)
	k.cyl("lens", 0.245, 0.38, (0, 0, lamp_height), status, seg=16, bevel=0)
	for x in (-0.25, 0.25):
		k.cyl("guard", 0.036, 0.38, (x, 0, lamp_height), trim, seg=8, bevel=0)
	k.cyl("cap", 0.288, 0.18, (0, 0, 3.01), orange, seg=16, r2=0.25, bevel=0.03)

	# One static mesh lets all pieces sharing a finish use a single surface.
	bpy.ops.object.select_all(action="SELECT")
	bpy.ops.object.convert(target="MESH")
	bpy.ops.object.join()
	pole = bpy.context.active_object
	pole.name = "power_pole"
	bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
	k.objs = [pole]
	k.empty("lamp_status", (0, 0, lamp_height))


def _power_cable(k):
	segments, sides = 12, 6
	radius, sag = 0.032, 0.36
	vertices, faces = [], []
	for ring in range(segments + 1):
		t = ring / segments
		# Parallel rings keep the ends flush and the diameter fixed when Godot scales +Z (Blender -Y).
		height = -4 * sag * t * (1 - t)
		for side in range(sides):
			angle = math.tau * side / sides
			vertices.append((radius * math.cos(angle), -t, height + radius * math.sin(angle)))
			if ring:
				a = (ring - 1) * sides + side
				b = (ring - 1) * sides + (side + 1) % sides
				faces.append((a, b, b + sides, a + sides))
	mesh = bpy.data.meshes.new("power_cable")
	mesh.from_pydata(vertices, [], faces)
	mesh.materials.append(k.finish("insulation", CHARCOAL))
	for face in mesh.polygons:
		face.use_smooth = True
	cable = bpy.data.objects.new("power_cable", mesh)
	bpy.context.scene.collection.objects.link(cable)
	k.objs.append(cable)



BUILDERS = {"crate": _crate, "smelter": _smelter, "drill": _drill, "drone_hub": _drone_hub, "solar": _solar,
	"battery": _battery, "refinery": _refinery, "fabricator": _fabricator,
	"crash_pod": _crash_pod, "drone": _drone,
	"vein_extractor": _vein_extractor, "grow_dome": _grow_dome,
	"shore_pump": _shore_pump, "silo": _silo, "burner_gen": _burner_gen,
	"habitat": _habitat, "signal_spire": _signal_spire,
	"power_pole": _power_pole, "power_cable": _power_cable}


def build(name):
	k = Kit()
	BUILDERS[name](k)
	return k.objs


def export(name, path, export_fn):
	objs = build(name)
	export_fn(objs, path)
