"""Original explorer suit and pickaxe. Reuse the sprite kit's shapes, then skin rigid panels."""
from math import pi

import bpy

from building_models import Kit
import colonist_sprites as shapes
from colonist_motion import armature, SIDES, LEG, ARM, PELVIS, HEAD_DISTANCE, BLADE_ROOT, BLADE_SPAN, SWEEP

FRONT = (pi / 2, 0, 0)
SIDE = (0, pi / 2, 0)


class Suit:
	def __init__(self, kit):
		self.shell = kit.mat("tint_suit__enamel", (0.99, 0.98, 0.96), 0.36)
		self.cloth = kit.mat("tint_suit__canvas", (0.88, 0.84, 0.78))
		self.pipe = kit.mat("tint_accent__piping", (0.93, 0.97, 0.96), 0.38)
		self.glass = kit.mat("tint_visor__glass", (0.59, 0.79, 0.91), 0.18, 0.2)
		self.glint = kit.mat("emit_reflection", (0.68, 0.96, 1.0), 0.2, emit=0.32)
		self.lamp = kit.mat("emit_chest", (0.32, 0.93, 1.0), emit=0.7)
		self.rubber = kit.mat("graphite", (0.17, 0.19, 0.23))
		self.trim = kit.mat("slate", (0.29, 0.33, 0.39), 0.4)
		self.metal = kit.mat("titanium", (0.56, 0.63, 0.67), 0.34, 0.42)
		self.seam = kit.mat("saddle", (0.76, 0.44, 0.23))
		self.grip = kit.mat("walnut", (0.50, 0.29, 0.18))


def _helmet(head, m):
	shapes.sphere("dome", 0.269, m.shell, head, scale=(1, 1.025, 1.02), seg=48)
	# Conform the oval glazing and its seals to the dome, keeping the edges proud of the shell.
	lens = shapes.sphere("glass", 1, m.glass, head, seg=48)
	for vertex in lens.data.vertices:
		x, y, z = vertex.co
		vertex.co = (0.247 * x, -0.293 + 0.139 * x*x + 0.078 * z*z + 0.018 * y, 0.202 * z)
	for radius, width, material in [(1.04, 0.055, m.pipe), (0.99, 0.064, m.rubber)]:
		seal = shapes.torus("seal", radius, width, material, head, seg=48, ring=8)
		for vertex in seal.data.vertices:
			x, z, y = vertex.co
			vertex.co = (0.247*x, -0.298 + 0.139*x*x + 0.078*z*z - 0.23*y, 0.202*z)
	for x, z, size in [(-0.109, 0.103, 0.043), (-0.047, 0.138, 0.014)]:
		# Two small sky glints keep the visor readable even when the scene has no reflection probe.
		y = -0.308 + 0.139 * (x / 0.247)**2 + 0.078 * (z / 0.202)**2
		shapes.sphere("sky", size, m.glint, head, (x, y, z), (0.56, 0.18, 1), (-0.44, 0.36, -0.54), seg=16)
	for side in SIDES.values():
		for x, r, mat in [(0.25, 0.103, m.rubber), (0.267, 0.087, m.pipe), (0.278, 0.069, m.shell)]:
			shapes.cyl("ear", r, 0.025, mat, head, (side*x, 0, 0), SIDE, seg=24)
		shapes.torus("crown", 0.246, 0.005, m.cloth, head, (side * 0.118, 0, 0), SIDE, ring=6)


def _body(chest, pelvis, m):
	shapes.box("hips", (0.443, 0.323, 0.26), m.cloth, pelvis, (0, 0, -0.012), round_=0.43)
	shapes.capsule("waist", 0.216, 0.145, m.shell, chest, (0, 0, 0.292), squash=0.78)
	shapes.box("jacket", (0.496, 0.354, 0.384), m.shell, chest, (0, 0, 0.368), round_=0.41)
	shapes.box("zip", (0.017, 0.02, 0.245), m.seam, chest, (0, -0.17, 0.214))
	for side in SIDES.values():
		shapes.box("strap", (0.064, 0.357, 0.378), m.trim, chest, (0.176*side, 0, 0.375),
				   (0, side*0.095, 0), round_=0.44)
		shapes.box("buckle", (0.069, 0.035, 0.058), m.metal, chest, (0.168*side, -0.177, 0.265))
		shapes.box("hip_piping", (0.225, 0.036, 0.035), m.pipe, pelvis, (side*0.095, -0.148, -0.031),
				   (0, -side*0.52, side*0.14))
	shapes.cyl("belt", 0.236, 0.082, m.rubber, chest, (0, 0, 0.095)).scale.y = 0.78
	shapes.box("clasp", (0.121, 0.045, 0.073), m.metal, chest, (0, -0.178, 0.095))
	shapes.box("panel", (0.274, 0.058, 0.139), m.cloth, chest, (0, -0.179, 0.34))
	shapes.box("panel_face", (0.248, 0.032, 0.121), m.shell, chest, (0, -0.198, 0.34))
	shapes.cyl("gauge", 0.044, 0.017, m.trim, chest, (-0.06, -0.217, 0.34), FRONT)
	shapes.cyl("light", 0.032, 0.017, m.lamp, chest, (-0.06, -0.223, 0.34), FRONT)
	for z in (0.316, 0.365):
		shapes.cyl("switch", 0.018, 0.022, m.seam, chest, (0.062, -0.218, z), FRONT, seg=12)
	for z, radius, mat in [(0.526, 0.198, m.trim), (0.552, 0.20, m.pipe), (0.58, 0.18, m.rubber)]:
		shapes.cyl("collar", radius, 0.038, mat, chest, (0, 0, z))
	shapes.box("pack", (0.456, 0.253, 0.565), m.cloth, chest, (0, 0.251, 0.32))
	shapes.box("flap", (0.411, 0.225, 0.218), m.shell, chest, (0, 0.292, 0.493))
	shapes.box("filter", (0.27, 0.107, 0.166), m.trim, chest, (0, 0.346, 0.153))
	for z in (0.12, 0.157, 0.194):
		shapes.box("vent", (0.194, 0.016, 0.018), m.rubber, chest, (0, 0.403, z))
	for side in SIDES.values():
		shapes.box("tab", (0.077, 0.039, 0.055), m.pipe, chest, (side*0.102, 0.383, 0.317))
		shapes.cyl("port", 0.062, 0.038, m.trim, chest, (side*0.225, 0.25, 0.42), SIDE)


def _leg(thigh, shin, boot, side, m):
	shapes.capsule("trousers", 0.119, LEG-0.108, m.shell, thigh, (0, 0, -0.032), taper=0.89)
	shapes.box("pocket", (0.066, 0.156, 0.155), m.cloth, thigh, (side*0.097, 0, -0.196))
	shapes.box("flap", (0.065, 0.168, 0.043), m.shell, thigh, (side*0.11, 0, -0.143))
	shapes.capsule("calf", 0.109, 0.206, m.shell, shin, taper=0.92)
	shapes.box("knee", (0.159, 0.078, 0.166), m.trim, shin, (0, -0.076, -0.005), round_=0.47)
	shapes.box("pad", (0.132, 0.041, 0.116), m.metal, shin, (0, -0.111, -0.005))
	shapes.cyl("hem", 0.111, 0.038, m.cloth, shin, (0, 0, -0.184))
	shapes.cyl("gaiter", 0.099, 0.24, m.rubber, shin, (0, 0, -0.31), r2=0.107)
	for z in (-0.235, -0.28, -0.325):
		shapes.box("rib", (0.121, 0.028, 0.022), m.trim, shin, (0, -0.093, z))
	shapes.box("boot", (0.216, 0.332, 0.184), m.trim, boot, (0, -0.049, -0.012), round_=0.43)
	shapes.box("sole", (0.222, 0.351, 0.055), m.rubber, boot, (0, -0.053, -0.0975))
	shapes.box("toe", (0.207, 0.16, 0.11), m.rubber, boot, (0, -0.146, -0.033), round_=0.4)


def _arm(arm, sleeve, glove, side, m):
	shapes.capsule("sleeve", 0.104, ARM-0.082, m.shell, arm, taper=0.85)
	shapes.cyl("badge_rim", 0.072, 0.021, m.seam, arm, (0.092*side, 0, -0.051), SIDE)
	shapes.cyl("badge", 0.054, 0.022, m.pipe, arm, (0.102*side, 0, -0.051), SIDE)
	shapes.sphere("elbow", 0.091, m.cloth, arm, (0, 0, -ARM), seg=20)
	shapes.capsule("gauntlet", 0.089, 0.137, m.shell, sleeve, (0, 0, -0.038), taper=1.09)
	shapes.cyl("band", 0.101, 0.042, m.pipe, sleeve, (0, 0, -0.186))
	shapes.cyl("cuff", 0.096, 0.047, m.rubber, sleeve, (0, 0, -0.241))
	shapes.box("glove", (0.146, 0.177, 0.188), m.rubber, glove, round_=0.45)
	shapes.box("knuckles", (0.056, 0.141, 0.105), m.trim, glove, (0.055*side, 0, 0.01))
	shapes.sphere("thumb", 0.047, m.trim, glove, (-0.042*side, -0.064, 0.012), (1, 1, 1.5), seg=16)


def _pick(pick, m):
	shapes.cyl("haft", 0.033, 1.0, m.grip, pick, (0, 0, 0.33), seg=16)
	for z in (-0.15, 0.126, 0.41, 0.701):
		shapes.cyl("binding", 0.041, 0.053, m.trim, pick, (0, 0, z), seg=16)
	shapes.box("socket", (0.136, 0.159, 0.145), m.trim, pick, (0, 0, HEAD_DISTANCE))
	for side in SIDES.values():
		shapes.box("pin", (0.035, 0.089, 0.078), m.metal, pick, (side*0.063, 0, HEAD_DISTANCE))
		# Forge a curved taper in the swing plane, with both points swept back toward the grip.
		blade = shapes.cyl("blade", 0.061, BLADE_SPAN, m.metal, pick, seg=12, r2=0.003, bevel=0)
		for vertex in blade.data.vertices:
			x, y, z = vertex.co
			along = z + BLADE_SPAN / 2
			vertex.co = (x*0.73, side*(along+BLADE_ROOT), HEAD_DISTANCE - side*y - along*SWEEP)


def _paint(piece):
	"""Soft, local value gradients survive the game's flat ambient light and preset tints."""
	colors = piece.data.color_attributes.new(name="paint", type="BYTE_COLOR", domain="POINT")
	for vertex in piece.data.vertices:
		normal = vertex.normal
		value = 0.76 + normal.z * 0.21 - normal.x * 0.11
		if piece.name == "glass":
			# The sky is brightest over the left brow, with a deeper ocean blue below.
			x, _, z = vertex.co
			value = max(0.06, min(1.0, 0.44 + 2.4*z - 0.97*x))
		colors.data[vertex.index].color = (value, value, min(1.0, value + 0.035), 1)


def _skin(rig, name, parts):
	"""Collapse dozens of rigid pieces into one draw per shared material, with no vertex drift."""
	bpy.ops.object.select_all(action="DESELECT")
	mesh = bpy.data.objects.new(name, bpy.data.meshes.new(name))
	bpy.context.scene.collection.objects.link(mesh)
	mesh.select_set(True)
	bpy.context.view_layer.objects.active = mesh
	for pivot in parts:
		for piece in pivot.children:
			# Sprite close-ups use subdivision. Two bevel rings suffice at gameplay scale.
			for modifier in list(piece.modifiers):
				if modifier.type == "SUBSURF":
					piece.modifiers.remove(modifier)
			group = piece.vertex_groups.new(name=pivot["joint"])
			group.add(range(len(piece.data.vertices)), 1.0, "REPLACE")
			_paint(piece)
			piece.select_set(True)
	bpy.ops.object.convert(target="MESH")
	bpy.ops.object.join()
	# Joining into an empty mesh leaves the active colour unset. Godot reads COLOR_0.
	mesh.data.color_attributes.active_color_index = 0
	mesh.data.color_attributes.render_color_index = 0
	mesh.parent = rig
	mesh.modifiers.new("explorer", "ARMATURE").object = rig
	for pivot in parts:
		bpy.data.objects.remove(pivot, do_unlink=True)


def build():
	kit = Kit()
	shapes.S["scene"] = bpy.context.scene
	m = Suit(kit)
	rig = armature()
	# The x-ray overlay rejects self-occlusion relative to the skin origin. Keep it at
	# the pelvis while the parent remains the footprint pivot for world placement.
	rig.parent = kit.empty("footprint", (0, 0, 0))
	rig.location = PELVIS
	parts = {}
	for bone in rig.data.bones:
		if bone.name.startswith("anim_"):
			pivot = kit.empty("pivot", bone.head_local)
			pivot["joint"] = bone.name
			parts[bone.name.removeprefix("anim_")] = pivot
	_helmet(parts["head"], m)
	_body(parts["chest"], parts["pelvis"], m)
	for suffix, side in SIDES.items():
		_leg(parts["thigh_" + suffix], parts["shin_" + suffix], parts["boot_" + suffix], side, m)
		_arm(parts["arm_" + suffix], parts["sleeve_" + suffix], parts["glove_" + suffix], side, m)
	pick = parts.pop("pick")
	_pick(pick, m)
	_skin(rig, "suit", parts.values())
	_skin(rig, "pick_axe", [pick])
	return rig
