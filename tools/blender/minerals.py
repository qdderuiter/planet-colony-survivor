"""Low-poly mineral clusters. Metres, Z up, -Y towards the gameplay camera."""
import math
import random

import bpy

# Main block, fracture colour (sRGB), silhouette. Rock variants share one deposit type.
MINERALS = {
	"rock": ("92918a", "b6b3ae", "boulder"),
	"rock_teal": ("338b89", "58b5ab", "boulder"),
	"rock_brown": ("a27a50", "c39967", "boulder"),
	"iron": ("625e56", "d2dee1", "veins"),
	"copper": ("77543e", "ff9139", "veins"),
	"coal": ("38383c", "505056", "coal"),
	"bauxite": ("b66942", "de9355", "ridge"),
	"sulfur": ("98804a", "e6cb51", "split"),
	"crystal": ("775044", "f69239", "spire"),
	"gold": ("76767a", "efb745", "shelf"),
	"titanium": ("4e526c", "939cbe", "split"),
	"salt": ("acafb2", "e2dace", "split"),
	"lithium": ("766780", "c08ad8", "spire"),
	"uranium": ("395153", "93bc51", "ridge"),
}

# Centre, half-width, half-depth, height and yaw of the principal stones.
LAYOUTS = {
	"boulder": [(-.04, .05, .61, .49, .72, -.23)],
	"coal": [(-.18, .09, .39, .41, .78, -.5), (.31, .06, .30, .35, .57, .2),
		(.08, -.28, .23, .21, .33, .3)],
	"ridge": [(-.09, .07, .52, .43, .64, -.32), (.37, -.12, .26, .24, .33, .3)],
	"split": [(.17, .08, .39, .39, .73, .4), (-.31, -.04, .31, .33, .48, -.6)],
	"shelf": [(-.06, -.06, .55, .35, .43, .24), (.23, .23, .34, .27, .61, -.2)],
	"spire": [(0, .04, .53, .42, .32, .1)],
}

# Cross-section from the front foot over the crest to the back foot (depth, height).
VEIN_PROFILE = [(-1, 0), (-.70, .62), (-.28, 1), (.59, .92), (1, .42), (.93, 0)]
# Across each slab, raise the two central cuts to form a continuous exposed ore band.
VEIN_CUTS = [(-1, .63), (-.45, 1), (.16, 1.04), (1, .73)]
CHIP_RADIUS = .11  # Below this radius the shoulder ring adds little at colony zoom.
ORE_BAND_END = 2  # The two inner VEIN_CUTS bound the ore.
VEIN_SHEAR_M = .19
# Centre, half-width, half-depth and height in metres.
VEIN_SLABS = [(-.19, .06, .31, .43, .64), (.23, -.05, .29, .41, .45)]
PENTAGON_SIDES = 5
FACET_SIDES = (5, 6, 7)


def build(kind):
	"""One opaque surface. Corner colours keep neighbouring faces sharply separated."""
	body, ore, layout = MINERALS[kind]
	rng = random.Random(kind)
	verts, faces, colours = [], [], []

	def face(indices, colour):
		faces.append(indices)
		value = rng.uniform(.86, 1.08)
		# Blender expects linear RGB. Keep bright copper inside the vertex colour range.
		colours.append(tuple(min(1, (v / 255) ** 2.2 * value) for v in bytes.fromhex(colour)) + (1.0,))

	def veined_slab(x, y, width, depth, height):
		start = len(verts)
		n = len(VEIN_PROFILE)
		for cut, (across, scale) in enumerate(VEIN_CUTS):
			for along, rise in VEIN_PROFILE:
				# Shear the whole profile so both exposed bands follow the same diagonal.
				verts.append((x + width * across + VEIN_SHEAR_M * along, y + depth * along * scale,
					height * rise * scale))
			if cut == 0:
				face(tuple(range(start, start + n)), body)
				continue
			prev = start + (cut - 1) * n
			for i in range(n):
				a, b = prev + i, prev + (i + 1) % n
				face((a, a+n, b+n, b), ore if cut == ORE_BAND_END and i != n-1 else body)
		face(tuple(reversed(range(len(verts) - n, len(verts)))), body)

	def stone(x, y, rx, ry, height, yaw, colour, *, seam=False, lean=None):
		# A broad shoulder and an off-centre crown, or a long prism with a cut tip.
		prism = lean is not None
		chip = rx < CHIP_RADIUS and layout in ("boulder", "veins", "coal")
		n = PENTAGON_SIDES if prism or chip else rng.choice(FACET_SIDES)
		start = len(verts)
		angles = [math.tau * i / n + rng.uniform(-.13, .13) for i in range(n)]
		outline = [(math.cos(a) * rx, math.sin(a) * ry) for a in angles]
		dx = lean if prism else rng.uniform(-.32, .32) * rx
		dy = rng.uniform(-.24, .24) * ry
		c, s = math.cos(yaw), math.sin(yaw)
		if chip:
			for u, v in outline:
				verts.append((x + u*c - v*s, y + u*s + v*c, 0))
			tip = len(verts)
			verts.append((x + dx, y + dy, height))
			face(tuple(reversed(range(start, tip))), colour)
			for i in range(n):
				face((start + i, start + (i+1) % n, tip), colour)
			return
		for u, v in outline:
			for radius, z in ((.85, 0), (1, rng.uniform(.72, .83) if prism else rng.uniform(.33, .65))):
				r = radius * rng.uniform(.91, 1.09)
				verts.append((x + (u*c - v*s)*r + dx*z, y + (u*s + v*c)*r + dy*z, height*z))
		tip = len(verts)
		verts.append((x + dx, y + dy, height))
		face(tuple(reversed(range(start, tip, 2))), colour)
		vein = rng.randrange(n)
		for i in range(n):
			a, b = start + i*2, start + ((i+1) % n)*2
			face((a, b, b+1, a+1), colour)
			face((a+1, b+1, tip), ore if seam and (i-vein) % n < 2 else colour)

	if layout == "veins":
		for slab in VEIN_SLABS:
			veined_slab(*slab)
	else:
		for index, block in enumerate(LAYOUTS[layout]):
			stone(*block, body, seam=index == 0 and layout in ("ridge", "split", "shelf"))
	if layout == "spire":
		for x, y, h, lean in [(-.19, .06, .70, -.23), (.04, .12, .99, .07), (.22, -.09, .58, .22)]:
			stone(x, y, .15, .16, h, x, ore, lean=lean)

	# Broken pieces collect on one flank, with a smaller chip across the gap.
	side = rng.choice((-1, 1))
	for x, y, r, colour in [(.38, -.31, .17, ore), (.59, -.22, .10, body),
			(.21, -.43, .08, body), (-.54, -.13, .13, ore), (-.64, .02, .055, body)]:
		stone(side*x, y, r, r*.84, r*rng.uniform(.85, 1.6), rng.random()*math.tau, colour)

	mesh = bpy.data.meshes.new(kind)
	mesh.from_pydata(verts, [], faces)
	attr = mesh.color_attributes.new(name="Stone", type="FLOAT_COLOR", domain="CORNER")
	for poly, colour in zip(mesh.polygons, colours):
		for loop in poly.loop_indices:
			attr.data[loop].color = colour
	mat = bpy.data.materials.new(kind)
	mat.use_nodes = True
	bsdf = mat.node_tree.nodes.get("Principled BSDF")
	bsdf.inputs["Roughness"].default_value = .88
	vertex = mat.node_tree.nodes.new("ShaderNodeVertexColor")
	vertex.layer_name = attr.name
	mat.node_tree.links.new(vertex.outputs["Color"], bsdf.inputs["Base Color"])
	mesh.materials.append(mat)
	obj = bpy.data.objects.new(kind, mesh)
	bpy.context.scene.collection.objects.link(obj)
	return obj
