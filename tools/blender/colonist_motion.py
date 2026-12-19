"""Bake in-place cycles on the explorer armature. Positions are metres, forward is -Y."""
from math import cos, sin, tau, pi, sqrt

import bpy
from mathutils import Euler, Vector

FPS = 60
WALK_FRAMES = 24
CYCLES = {"idle": 144, "walk": WALK_FRAMES, "mine": 48}
# Player.SPEED in px/s, Space.PX_TO_M in metres/px. Test the imported track against both.
STRIDE = 240 * (1.47 / 64) * WALK_FRAMES / FPS
CONTACT = 0.40  # fraction of one stride with each boot fixed in world space
IMPACT = 5.5 / 8  # Player.SWING_IMPACT
SIDES = {"r": -1, "l": 1}
ANKLE = 0.125
LEG = 0.42  # hip to knee and knee to ankle
ARM = 0.345  # shoulder to elbow and elbow to palm
HIP = ANKLE + 2 * LEG
HIP_OFFSET = 0.129
SHOULDER_OFFSET = 0.303
PELVIS = Vector((0, 0, HIP))
SHOULDER = 0.455  # above pelvis
HELMET = 0.765
GRIP_SPACING = 0.265
HEAD_DISTANCE = 0.83  # metres along the shaft from the rear hand
BLADE_SPAN = 0.265
BLADE_ROOT = 0.0525
SWEEP = 0.31  # metres back toward the grip per metre of blade
DOWN = Vector((0, 0, -1))
UP = -DOWN


def joints():
	"""Bone, parent, rest pivot. Attachment bones inherit the animated part's transform."""
	yield "anim_pelvis", None, PELVIS
	yield "anim_chest", "anim_pelvis", PELVIS
	yield "anim_head", "anim_chest", PELVIS + UP * HELMET
	yield "socket_backpack", "anim_chest", PELVIS + Vector((0, 0.165, 0.32))
	yield "lamp_chest", "anim_chest", PELVIS + Vector((-0.06, -0.216, 0.34))
	for suffix, side in SIDES.items():
		hip = Vector((side * HIP_OFFSET, 0, HIP))
		shoulder = Vector((side * SHOULDER_OFFSET, 0, HIP + SHOULDER))
		yield "anim_thigh_" + suffix, "anim_pelvis", hip
		yield "anim_shin_" + suffix, "anim_thigh_" + suffix, hip + DOWN * LEG
		yield "anim_boot_" + suffix, "anim_shin_" + suffix, hip + DOWN * (2 * LEG)
		yield "socket_boot_" + suffix, "anim_boot_" + suffix, hip + DOWN * HIP
		yield "anim_arm_" + suffix, "anim_chest", shoulder
		yield "anim_sleeve_" + suffix, "anim_arm_" + suffix, shoulder + DOWN * ARM
		yield "anim_glove_" + suffix, "anim_sleeve_" + suffix, shoulder + DOWN * (2 * ARM)
	grip = Vector((-SHOULDER_OFFSET, 0, HIP + SHOULDER - 2 * ARM))
	yield "socket_hand_tool", "anim_glove_r", grip
	yield "anim_pick", "socket_hand_tool", grip
	yield "socket_pick_tip", "anim_pick", grip + Vector((0, -BLADE_ROOT - BLADE_SPAN, HEAD_DISTANCE - BLADE_SPAN * SWEEP))


def armature():
	data = bpy.data.armatures.new("explorer")
	rig = bpy.data.objects.new("colonist", data)
	bpy.context.scene.collection.objects.link(rig)
	bpy.context.view_layer.objects.active = rig
	rig.select_set(True)
	bpy.ops.object.mode_set(mode="EDIT")
	for name, parent, pivot in joints():
		bone = data.edit_bones.new(name)
		bone.head = pivot - PELVIS
		# Parallel rest axes let each baked rotation be relative to the parent directly.
		bone.tail = bone.head + Vector((0, 0.08, 0))
		if parent:
			bone.parent = data.edit_bones[parent]
	bpy.ops.object.mode_set(mode="OBJECT")
	return rig


def _rotation(x=0, y=0, z=0):
	return Euler((x, y, z)).to_quaternion()


def _bend(start, end, pole, length):
	"""Two equal links meet on the perpendicular bisector, toward the knee/elbow pole."""
	span = end - start
	axis = span.normalized()
	out = (pole - axis * pole.dot(axis)).normalized()
	height = sqrt(max(0, length ** 2 - span.length_squared / 4))
	joint = (start + end) / 2 + out * height
	return DOWN.rotation_difference(joint - start), DOWN.rotation_difference(end - joint)


def _step(phase):
	"""Return ankle travel, lift and pitch. The passing pose starts the cycle close to idle."""
	t = (phase + 0.5) % 1 - 0.5
	if abs(t) <= CONTACT / 2:
		return STRIDE * t, 0, 0
	# Cubic Hermite return stroke matches the belt speed at both ends of contact.
	u = ((t % 1) - CONTACT / 2) / (1 - CONTACT)
	y = STRIDE * (CONTACT / 2 + (1 - CONTACT) * u - u * u * (3 - 2 * u))
	lift = sin(pi * u) ** 2
	return y, 0.19 * lift, lift * (0.32 + 0.5 * sin(tau * u))


def _swing(phase):
	"""A deliberate wind-up, quick strike and slower recovery. Both palms follow one shaft."""
	# Phase, handle elevation, rear hand depth and height, torso pitch, crouch.
	keys = [(0, 0.55, 0.40, 1.03, 0.10, 0.045),
			(0.43, 1.29, 0.45, 1.31, -0.045, 0.026),
			(IMPACT, -0.42, 0.42, 0.925, 0.46, 0.145),
			(0.76, -0.39, 0.42, 0.93, 0.44, 0.14),
			(1, 0.55, 0.40, 1.03, 0.10, 0.045)]
	for a, b in zip(keys, keys[1:]):
		if phase <= b[0]:
			t = (phase - a[0]) / (b[0] - a[0])
			ease = t * t * (3 - 2 * t)
			angle, depth, height, pitch, drop = [x + (y - x) * ease for x, y in zip(a[1:], b[1:])]
			# Tilt across the body so the leading hand closes around the same handle.
			tool = _rotation(pi / 2 - angle) @ _rotation(y=0.36)
			return Vector((-0.12, -depth, height)), tool, pitch, drop


def _pose(clip, phase):
	walk = clip == "walk"
	mining = clip == "mine"
	breath = 1 - cos(tau * phase)
	stride = sin(tau * phase) if walk else 0
	pitch = 0.095 if walk else 0.018
	drop = 0.043 + 0.122 * stride ** 2 if walk else 0.017 + 0.006 * breath
	if mining:
		grip, tool, pitch, drop = _swing(phase)
	pelvis = PELVIS - UP * drop
	chest = _rotation(pitch, 0, -0.17 if mining else -0.095 * stride)
	pose = {"anim_pelvis": _rotation(), "anim_chest": chest,
			"anim_head": _rotation(pitch * 0.55, 0, 0.035 * stride)}
	for suffix, side in SIDES.items():
		hip = pelvis + Vector((side * HIP_OFFSET, 0, 0))
		y, lift, toe = _step(phase + (0.5 if side > 0 else 0)) if walk else (0, 0, 0)
		if mining:
			y = -side * 0.156
		ankle = Vector((hip.x + side * (0.07 if mining else 0.012), y, ANKLE + lift))
		thigh, shin = _bend(hip, ankle, Vector((side * 0.13, -1, 0)), LEG)
		# Rotation-only limb chains conserve link lengths. Only the root needs translation keys.
		pose["anim_thigh_" + suffix] = thigh
		pose["anim_shin_" + suffix] = shin
		pose["anim_boot_" + suffix] = _rotation(toe, 0, side * 0.08)

		shoulder = pelvis + chest @ Vector((side * SHOULDER_OFFSET, 0, SHOULDER))
		if mining:
			hand = grip if side < 0 else grip + tool @ (UP * GRIP_SPACING)
			arm, sleeve = _bend(shoulder, hand, Vector((side, 0.32, -0.85)), ARM)
		else:
			swing = side * stride
			arm = _rotation(0.15 + 0.65 * swing, -side * 0.13)
			sleeve = _rotation(-0.17 + 0.75 * swing - (0.32 if walk else 0.018 * breath), -side * 0.15)
		pose["anim_arm_" + suffix] = arm
		pose["anim_sleeve_" + suffix] = sleeve
		pose["anim_glove_" + suffix] = sleeve
	pose["socket_hand_tool"] = tool if mining else pose["anim_glove_r"]
	return pelvis, pose


def animate(rig):
	scene = bpy.context.scene
	scene.render.fps = FPS
	scene.frame_start, scene.frame_end = 0, max(CYCLES.values())
	ad = rig.animation_data_create()
	for clip, frames in CYCLES.items():
		ad.action = bpy.data.actions.new(clip)
		for frame in range(frames + 1):
			pelvis, pose = _pose(clip, (frame % frames) / frames)
			root = rig.pose.bones["anim_pelvis"]
			root.location = pelvis - PELVIS
			root.keyframe_insert("location", frame=frame)
			for name, rotation in pose.items():
				bone = rig.pose.bones[name]
				parent = pose[bone.parent.name] if bone.parent else _rotation()
				bone.rotation_quaternion = parent.inverted() @ rotation
				bone.keyframe_insert("rotation_quaternion", frame=frame)
			# Settlers play idle/walk without toggling pick_* visibility.
			pick = rig.pose.bones["anim_pick"]
			pick.scale = (1.0 if clip == "mine" else 0.001,) * 3
			pick.keyframe_insert("scale", frame=frame)
		track = ad.nla_tracks.new()
		track.name = clip
		track.strips.new(clip, 0, ad.action)
		ad.action = None
		track.mute = True
	scene.frame_set(0)
